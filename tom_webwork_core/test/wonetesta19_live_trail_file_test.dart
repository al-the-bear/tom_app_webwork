/// wonetesta19 — D13 §12.6: a session's trail file in the VS Code extension's
/// live-trail format, byte for byte, and its two bounds.
///
/// The fixtures under `test/fixtures/live_trail/` were written by the
/// extension's own `LiveTrailWriter` (its compiled `out/`) driven through the
/// same scenario by `tool/live_trail_fixture/generate.js`; regenerate them
/// with that script when the extension's format changes.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

String _fixture(String name) =>
    File('test/fixtures/live_trail/$name').readAsStringSync();

/// The records of the generator's scenario: run 1 with every block kind, a
/// stalled run that failed, a cancelled run, then [shortRuns] short runs.
List<WebworkAiTrailRecord> _scenario({int shortRuns = 0}) {
  final records = <WebworkAiTrailRecord>[];
  var seq = 0;
  void add(String run, int minute, WebworkAiTrailEvent e) =>
      records.add(WebworkAiTrailRecord(
        sessionId: 'default',
        runId: run,
        seq: ++seq,
        at: DateTime(2026, 10, 12, 14, minute).toUtc(),
        event: e,
      ));

  add('r1', 30, const WebworkAiRunStarted(
      task: WebworkAiTask.agent, transportId: 'hosted-cli'));
  add('r1', 30, const WebworkAiUserPrompt(
      instruction: 'Rename the plan section.\nKeep its children.'));
  add('r1', 30, const WebworkAiSystemInit(model: 'claude-sonnet-4-5'));
  add('r1', 30, const WebworkAiThinkingDelta('Let me '));
  add('r1', 30, const WebworkAiThinkingDelta('look first.'));
  add('r1', 30, const WebworkAiTextDelta('Reading the section.'));
  add('r1', 30, const WebworkAiToolCall(
      callId: 'c1',
      name: 'webwork_get_section',
      arguments: {'sectionId': '7f3c9e21', 'depth': 1}));
  add('r1', 30, const WebworkAiToolResult(
      callId: 'c1', isError: false, text: '# Plan\nThree beds.', fullLength: 18));
  add('r1', 30, WebworkAiToolCall(
      callId: 'c2',
      name: 'webwork_update_section',
      arguments: {'sectionId': '7f3c9e21', 'headline': 'x' * 2100}));
  add('r1', 30, WebworkAiToolResult(
      callId: 'c2', isError: false, text: 'y' * 900, fullLength: 5000));
  add('r1', 30, const WebworkAiRetry(attempt: 2, cause: 'HTTP 529 overloaded'));
  add('r1', 30, const WebworkAiTrailNotice('Waiting for background tasks.'));
  add('r1', 30, const WebworkAiThinkingDelta('Now rename.'));
  add('r1', 30, const WebworkAiTextDelta('Renamed **Plan**.'));
  add('r1', 31, const WebworkAiUsage(
    inputTokens: 12412,
    outputTokens: 318,
    cacheReadTokens: 2000,
    cacheWriteTokens: 0,
    costUsd: 0.0119,
    apiDuration: Duration(milliseconds: 5200),
    models: [
      WebworkAiModelUsage(
        model: 'claude-sonnet-4-5',
        inputTokens: 12412,
        outputTokens: 318,
        cacheReadTokens: 2000,
        cacheWriteTokens: 0,
        costUsd: 0.0119,
      ),
    ],
  ));
  add('r1', 31, const WebworkAiRunEnded(WebworkAiRunOutcome.completed,
      rounds: 3, toolCalls: 2, duration: Duration(milliseconds: 6400)));

  add('r2', 32, const WebworkAiRunStarted(
      task: WebworkAiTask.summarize, transportId: 'standalone-node'));
  add('r2', 32, const WebworkAiUserPrompt(instruction: 'Summarize.'));
  add('r2', 32, const WebworkAiStall(Duration(seconds: 120)));
  add('r2', 32, const WebworkAiRunError(WebworkAiTransportErrorKind.timeout,
      'No answer from the AI server for 120 seconds.'));
  add('r2', 32, const WebworkAiRunEnded(WebworkAiRunOutcome.timeout));

  add('r3', 33, const WebworkAiRunStarted(
      task: WebworkAiTask.generate, transportId: 'hosted-cli'));
  add('r3', 33, const WebworkAiUserPrompt(instruction: 'Write an intro.'));
  add('r3', 33, const WebworkAiTextDelta('Once'));
  add('r3', 33, const WebworkAiRunEnded(WebworkAiRunOutcome.cancelled));

  for (var i = 4; i < 4 + shortRuns; i++) {
    add('r$i', 30 + i, const WebworkAiRunStarted(
        task: WebworkAiTask.categorize, transportId: 'hosted-cli'));
    add('r$i', 30 + i, WebworkAiUserPrompt(instruction: 'Run $i.'));
    add('r$i', 30 + i, WebworkAiTextDelta('Answer $i.'));
    add('r$i', 30 + i, WebworkAiRunEnded(WebworkAiRunOutcome.completed,
        rounds: 1, duration: Duration(seconds: i)));
  }
  return records;
}

String _render(List<WebworkAiTrailRecord> records, {String existing = ''}) {
  final session = WebworkLiveTrailSession(existing: existing);
  records.forEach(session.apply);
  return session.text;
}

void main() {
  test('WONETESTA19-F1: every block kind is written exactly as the '
      'extension writes it [1012]', () {
    expect(_render(_scenario()), _fixture('extension_kinds.md'));
  });

  test('WONETESTA19-F2: the file keeps the newest five runs, whole, as the '
      'extension does [1012]', () {
    expect(_render(_scenario(shortRuns: 4)), _fixture('extension_rolling.md'));
  });

  test('WONETESTA19-F3: a file found on disk is continued, not replaced '
      '[1012]', () {
    final all = _scenario(shortRuns: 4);
    // Runs 1–3 written by an earlier process, runs 4–7 by this one.
    final cut = all.indexWhere((r) => r.runId == 'r4');
    final earlier = _render(all.sublist(0, cut));
    expect(_render(all.sublist(cut), existing: earlier),
        _fixture('extension_rolling.md'));
  });

  test('WONETESTA19-F4: older runs are dropped whole to stay under the size '
      'bound; a run that alone outgrows it is clipped with a notice and still '
      'closed [1012]', () {
    var seq = 0;
    WebworkAiTrailRecord r(String run, WebworkAiTrailEvent e) =>
        WebworkAiTrailRecord(
            sessionId: 's', runId: run, seq: ++seq,
            at: DateTime(2026, 10, 12, 15).toUtc(), event: e);
    final session = WebworkLiveTrailSession(maxBytes: 64 * 1024);
    for (final run in ['a', 'b']) {
      session
        ..apply(r(run, const WebworkAiRunStarted(
            task: WebworkAiTask.generate, transportId: 't')))
        ..apply(r(run, WebworkAiUserPrompt(instruction: 'Run $run')))
        ..apply(r(run, WebworkAiTextDelta('${run * 20000}\n')))
        ..apply(r(run, const WebworkAiRunEnded(WebworkAiRunOutcome.completed)));
    }
    // Two runs of 20 kB fit in 64 KiB; the third pushes the first out.
    session
      ..apply(r('c', const WebworkAiRunStarted(
          task: WebworkAiTask.generate, transportId: 't')))
      ..apply(r('c', const WebworkAiUserPrompt(instruction: 'Run c')))
      ..apply(r('c', WebworkAiTextDelta('${'c' * 30000}\n')));
    expect(session.text, isNot(contains('User: Run a')));
    expect(session.text, contains('User: Run b'));
    expect(utf8.encode(session.text).length, lessThanOrEqualTo(64 * 1024));

    // A run that alone does not fit: older runs go, then it is clipped.
    for (var i = 0; i < 10; i++) {
      session.apply(r('c', WebworkAiTextDelta('${'d' * 10000}\n')));
    }
    session.apply(r('c', const WebworkAiRunEnded(WebworkAiRunOutcome.completed,
        toolCalls: 0, duration: Duration(seconds: 2))));
    final text = session.text;
    expect(text, isNot(contains('User: Run b')));
    expect(RegExp('## 🚀 PROMPT').allMatches(text), hasLength(1));
    expect(text, contains('the rest of its output is not recorded here.'));
    expect(text, contains('### ✅ DONE (rounds=0, toolCalls=0, 2000ms)'));
    expect(utf8.encode(text).length, lessThanOrEqualTo(64 * 1024));
  });

  test('WONETESTA19-F5: the file name carries the session id [1012]', () {
    expect(webworkLiveTrailFileName('default'), 'live-trail.default.md');
    expect(webworkLiveTrailFileName('chat'), 'live-trail.chat.md');
    expect(webworkLiveTrailFileName('a/b c'), 'live-trail.a_b_c.md');
  });

  test('WONETESTA22-F6: streamed thinking and text are written a line at a '
      'time, so a word split across deltas stays whole; a line is written as '
      'soon as it ends [1012]', () {
    var seq = 0;
    WebworkAiTrailRecord r(WebworkAiTrailEvent e) => WebworkAiTrailRecord(
        sessionId: 's', runId: 'a', seq: ++seq,
        at: DateTime(2026, 10, 12, 15).toUtc(), event: e);
    final session = WebworkLiveTrailSession()
      ..apply(r(const WebworkAiRunStarted(
          task: WebworkAiTask.summarize, transportId: 't')))
      ..apply(r(const WebworkAiUserPrompt(instruction: 'Sum up.')));
    expect(session.apply(r(const WebworkAiThinkingDelta('I am checking num'))),
        isFalse, reason: 'half a line is held back');
    expect(session.apply(r(const WebworkAiThinkingDelta('bers above 380.\nThen'))),
        isTrue, reason: 'a finished line is written at once');
    expect(session.text, endsWith('I am checking numbers above 380.\n'));
    session
      ..apply(r(const WebworkAiThinkingDelta(' I sum.')))
      ..apply(r(const WebworkAiTextDelta('The ans')))
      ..apply(r(const WebworkAiTextDelta('wer.')))
      ..apply(r(const WebworkAiRunEnded(WebworkAiRunOutcome.completed)));
    final text = session.text;
    expect(text, contains('above 380.\nThen I sum.\n'));
    expect(text, contains('### 💬 assistant\n\nThe answer.\n'));
    expect(text, isNot(contains('num\nbers')));
  });
}
