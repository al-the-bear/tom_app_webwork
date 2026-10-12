/// D13 §12.1 and §12.4: AI sessions as the main isolate sees them — which
/// session a request runs in, the refusal when that session is busy, and the
/// consolidated trails of every session.
///
/// Pure Dart. The isolates themselves belong to the provider package; what
/// lives here is what the shell and the trail view read, so neither has to
/// name the package that runs a session.
library;

import 'dart:async';

import 'ai_provider.dart';
import 'trail_event.dart';

/// The built-in session the §5 integration points run in.
const webworkAiDefaultSession = 'default';

/// The built-in session the D35 §7.4 agent run runs in.
const webworkAiChatSession = 'chat';

/// The session a request of [task] runs in (§12.1): the agent run in `chat`,
/// everything else in `default`.
String webworkAiSessionFor(WebworkAiTask task) => switch (task) {
      WebworkAiTask.agent => webworkAiChatSession,
      WebworkAiTask.generate ||
      WebworkAiTask.todoExecution ||
      WebworkAiTask.categorize ||
      WebworkAiTask.semanticSearch ||
      WebworkAiTask.summarize =>
        webworkAiDefaultSession,
    };

/// A request refused because its session already has a run (§12.1). Never
/// queued: a queued run would start at a moment nobody chose, against a
/// document that may have changed.
class WebworkAiSessionBusyException implements Exception {
  /// The session that is busy.
  final String sessionId;

  const WebworkAiSessionBusyException(this.sessionId);

  /// The notice the user is shown.
  String get message => 'The $sessionId AI session is busy.';

  @override
  String toString() => 'WebworkAiSessionBusyException($sessionId)';
}

/// The trails of every session, consolidated in the main isolate (§12.4).
///
/// Each session keeps its records of its newest `maxRuns` runs (twenty by
/// default); an older run is dropped whole, and the session events from
/// before it with it. The trail view reads this, and the trail files are fed
/// from [records].
class WebworkAiTrails {
  /// How many runs a session keeps in memory (§12.4).
  final int _maxRuns;

  final DateTime Function() _clock;
  final Map<String, List<WebworkAiTrailRecord>> _bySession = {};
  final Map<String, int> _seq = {};
  final Set<String> _running = {};
  final StreamController<WebworkAiTrailRecord> _records =
      StreamController<WebworkAiTrailRecord>.broadcast(sync: true);
  final StreamController<String> _changes =
      StreamController<String>.broadcast(sync: true);

  WebworkAiTrails({int maxRuns = 20, DateTime Function()? clock})
      : _maxRuns = maxRuns,
        _clock = clock ?? DateTime.now;

  /// Every record as it is made, in order.
  Stream<WebworkAiTrailRecord> get records => _records.stream;

  /// The id of a session whose trail or running state just changed.
  Stream<String> get changes => _changes.stream;

  /// The sessions that hold a record, in the order they first did.
  List<String> get sessions => List.unmodifiable(_bySession.keys);

  /// [sessionId]'s records, oldest first.
  List<WebworkAiTrailRecord> recordsOf(String sessionId) =>
      List.unmodifiable(_bySession[sessionId] ?? const []);

  /// Whether [sessionId] has a run in progress.
  bool isRunning(String sessionId) => _running.contains(sessionId);

  /// Records [event] in [sessionId], in the run [runId] (absent for a session
  /// event), and returns the record.
  WebworkAiTrailRecord record(
    String sessionId,
    WebworkAiTrailEvent event, {
    String? runId,
  }) {
    final seq = (_seq[sessionId] ?? 0) + 1;
    _seq[sessionId] = seq;
    final record = WebworkAiTrailRecord(
      sessionId: sessionId,
      runId: runId,
      seq: seq,
      at: _clock(),
      event: event,
    );
    final list = _bySession.putIfAbsent(sessionId, () => []);
    list.add(record);
    switch (event) {
      case WebworkAiRunStarted():
        _running.add(sessionId);
      case WebworkAiRunEnded():
        _running.remove(sessionId);
      case WebworkAiSessionOpened() ||
            WebworkAiSessionClosed() ||
            WebworkAiUserPrompt() ||
            WebworkAiSystemInit() ||
            WebworkAiThinkingDelta() ||
            WebworkAiTextDelta() ||
            WebworkAiToolCall() ||
            WebworkAiToolResult() ||
            WebworkAiRetry() ||
            WebworkAiUsage() ||
            WebworkAiStall() ||
            WebworkAiTrailNotice() ||
            WebworkAiRunError():
        break;
    }
    _bound(list);
    if (!_records.isClosed) {
      _records.add(record);
      _changes.add(sessionId);
    }
    return record;
  }

  /// Drops [sessionId]'s in-memory trail. Touches no file (§12.5).
  void clear(String sessionId) {
    if (_bySession.remove(sessionId) != null && !_changes.isClosed) {
      _changes.add(sessionId);
    }
  }

  /// Keeps the newest `_maxRuns` runs of [list].
  void _bound(List<WebworkAiTrailRecord> list) {
    final runs = <String>[];
    for (final record in list) {
      final runId = record.runId;
      if (runId != null && !runs.contains(runId)) runs.add(runId);
    }
    if (runs.length <= _maxRuns) return;
    final oldestKept = runs[runs.length - _maxRuns];
    final cut = list.indexWhere((r) => r.runId == oldestKept);
    list.removeRange(0, cut);
  }

  /// Closes the streams. A record made afterwards is kept and not announced.
  void dispose() {
    unawaited(_records.close());
    unawaited(_changes.close());
  }
}
