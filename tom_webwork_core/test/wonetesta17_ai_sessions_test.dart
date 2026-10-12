/// wonetesta17 — D13 §12.1 and §12.4 as the main isolate holds them: which
/// session a request runs in, the busy refusal, and the consolidated trails.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

void main() {
  test('WONETESTA17-C1: the agent run is chat, every other task default '
      '[1012]', () {
    for (final task in WebworkAiTask.values) {
      expect(
        webworkAiSessionFor(task),
        task == WebworkAiTask.agent ? 'chat' : 'default',
        reason: task.name,
      );
    }
  });

  test('WONETESTA17-C2: the busy refusal names its session [1012]', () {
    expect(const WebworkAiSessionBusyException('chat').message,
        'The chat AI session is busy.');
  });

  test('WONETESTA17-C3: records are numbered per session, timed in UTC, and '
      'say whether a run is in progress [1012]', () {
    var now = DateTime(2026, 10, 12, 16);
    final trails = WebworkAiTrails(clock: () => now);
    addTearDown(trails.dispose);
    final seen = <String>[];
    trails.records.listen((r) => seen.add('${r.sessionId}#${r.seq}'));

    trails.record('default', const WebworkAiSessionOpened(
      sessionId: 'default',
      sessionKind: WebworkAiSessionKind.internal,
    ));
    trails.record(
      'default',
      const WebworkAiRunStarted(task: WebworkAiTask.generate, transportId: 't'),
      runId: 'r1',
    );
    expect(trails.isRunning('default'), isTrue);
    now = now.add(const Duration(seconds: 1));
    trails.record('chat', const WebworkAiTextDelta('hi'), runId: 'r2');
    trails.record(
      'default',
      const WebworkAiRunEnded(WebworkAiRunOutcome.completed),
      runId: 'r1',
    );
    expect(trails.isRunning('default'), isFalse);
    expect(seen, ['default#1', 'default#2', 'chat#1', 'default#3']);
    expect(trails.sessions, ['default', 'chat']);
    expect(trails.recordsOf('chat').single.at,
        DateTime(2026, 10, 12, 16, 0, 1).toUtc());
  });

  test('WONETESTA17-C4: a session keeps its newest twenty runs, dropping an '
      'older run whole [1012]', () {
    final trails = WebworkAiTrails(maxRuns: 3);
    addTearDown(trails.dispose);
    trails.record('default', const WebworkAiSessionOpened(
      sessionId: 'default',
      sessionKind: WebworkAiSessionKind.internal,
    ));
    for (var i = 1; i <= 5; i++) {
      trails.record(
        'default',
        const WebworkAiRunStarted(task: WebworkAiTask.generate, transportId: 't'),
        runId: 'r$i',
      );
      trails.record('default', WebworkAiTextDelta('$i'), runId: 'r$i');
    }
    final runs = {for (final r in trails.recordsOf('default')) r.runId};
    expect(runs, {'r3', 'r4', 'r5'});

    final standard = WebworkAiTrails();
    addTearDown(standard.dispose);
    for (var i = 1; i <= 21; i++) {
      standard.record('chat', WebworkAiTextDelta('$i'), runId: 'r$i');
    }
    expect({for (final r in standard.recordsOf('chat')) r.runId},
        {for (var i = 2; i <= 21; i++) 'r$i'});
  });

  test('WONETESTA17-C5: clearing a session drops its trail and says so; a '
      'closed store records without failing [1012]', () {
    final trails = WebworkAiTrails();
    final changed = <String>[];
    trails.changes.listen(changed.add);
    trails.record('chat', const WebworkAiTextDelta('x'), runId: 'r1');
    trails.clear('chat');
    expect(trails.sessions, isEmpty);
    expect(changed, ['chat', 'chat']);
    trails.dispose();
    trails.record('chat', const WebworkAiTextDelta('y'), runId: 'r2');
    expect(trails.recordsOf('chat'), hasLength(1));
  });
}
