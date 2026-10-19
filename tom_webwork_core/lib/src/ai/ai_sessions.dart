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

/// Ids no user-created session may take: the two built-ins, and the name the
/// D36 quest view reads as the VS Code extension's own trail (§12.8).
const Set<String> webworkAiReservedSessionIds = {
  webworkAiDefaultSession,
  webworkAiChatSession,
  'anthropic',
};

final RegExp _sessionIdPattern = RegExp(r'^[a-z][a-z0-9-]{0,31}$');

/// Whether [id] is a well-formed session id (§12.1).
bool webworkIsAiSessionId(String id) => _sessionIdPattern.hasMatch(id);

/// One session as the app knows it (§12.1): its id, its name in the trail
/// view, its kind and, for a quest session, the quest folder it is bound to.
class WebworkAiSessionInfo {
  /// Stable and unique, `[a-z][a-z0-9-]{0,31}`; names the trail files.
  final String id;

  /// The label in the trail view.
  final String name;

  final WebworkAiSessionKind kind;

  /// For a [WebworkAiSessionKind.quest] session, the quest folder (absolute)
  /// it writes into; null for an internal session.
  final String? questFolder;

  const WebworkAiSessionInfo({
    required this.id,
    required this.name,
    this.kind = WebworkAiSessionKind.internal,
    this.questFolder,
  });

  /// Whether this is one of the two sessions every app has.
  bool get isBuiltIn =>
      id == webworkAiDefaultSession || id == webworkAiChatSession;

  WebworkAiSessionInfo renamed(String name) => WebworkAiSessionInfo(
        id: id,
        name: name,
        kind: kind,
        questFolder: questFolder,
      );

  Map<String, Object?> encode() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        if (questFolder != null) 'folder': questFolder,
      };

  /// The stored form [value] read back, or null when it is not one.
  static WebworkAiSessionInfo? decode(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final name = value['name'];
    final kind = value['kind'];
    final folder = value['folder'];
    if (id is! String || !webworkIsAiSessionId(id)) return null;
    if (webworkAiReservedSessionIds.contains(id)) return null;
    final sessionKind = WebworkAiSessionKind.values
        .where((k) => k.name == kind)
        .firstOrNull;
    if (sessionKind == null) return null;
    if (sessionKind == WebworkAiSessionKind.quest && folder is! String) {
      return null;
    }
    return WebworkAiSessionInfo(
      id: id,
      name: name is String && name.trim().isNotEmpty ? name : id,
      kind: sessionKind,
      questFolder: sessionKind == WebworkAiSessionKind.quest
          ? folder as String
          : null,
    );
  }
}

/// A session operation that cannot be done, with the sentence the user is
/// shown.
class WebworkAiSessionException implements Exception {
  final String message;

  const WebworkAiSessionException(this.message);

  @override
  String toString() => 'WebworkAiSessionException: $message';
}

/// The sessions of the app (§12.1, §12.8): the two built-ins and those the
/// user created, and which session a gesture runs in.
///
/// Pure Dart and main-isolate only. A root binds [persist] to keep the
/// user-created sessions in the device settings (`aiSessions`); [adopt] takes
/// what was read without writing it back.
class WebworkAiSessionRegistry {
  WebworkAiSessionRegistry();

  static const _builtIns = [
    WebworkAiSessionInfo(id: webworkAiDefaultSession, name: 'default'),
    WebworkAiSessionInfo(id: webworkAiChatSession, name: 'chat'),
  ];

  final List<WebworkAiSessionInfo> _created = [];
  String _actionSession = webworkAiDefaultSession;
  String _agentSession = webworkAiChatSession;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Writes the user-created sessions, answering whether the write landed.
  /// Null keeps them for this process only.
  Future<bool> Function(List<Object?> sessions)? persist;

  /// A change to the sessions or to which one a gesture runs in.
  Stream<void> get changes => _changes.stream;

  /// Every session: the built-ins first, then the user's in creation order.
  List<WebworkAiSessionInfo> get sessions =>
      List.unmodifiable([..._builtIns, ..._created]);

  /// The session [id], or null when there is none.
  WebworkAiSessionInfo? byId(String id) =>
      sessions.where((s) => s.id == id).firstOrNull;

  /// The session the §5 integration points run in.
  String get actionSession => _actionSession;

  /// The session the D35 §7.4 agent run runs in.
  String get agentSession => _agentSession;

  /// The session a request of [task] runs in.
  String sessionFor(WebworkAiTask task) =>
      task == WebworkAiTask.agent ? _agentSession : _actionSession;

  /// Runs the §5 actions in [id] from now on.
  void useForActions(String id) {
    _require(id);
    if (_actionSession == id) return;
    _actionSession = id;
    _changed();
  }

  /// Runs the agent in [id] from now on.
  void useForAgent(String id) {
    _require(id);
    if (_agentSession == id) return;
    _agentSession = id;
    _changed();
  }

  /// Creates a session named [name]: an internal one, or with [questFolder]
  /// a quest session writing into that folder. Its id is made from the name
  /// (§12.1) and is unique.
  Future<WebworkAiSessionInfo> create(String name, {String? questFolder}) {
    final label = name.trim();
    if (label.isEmpty) {
      throw const WebworkAiSessionException('A session needs a name.');
    }
    if (questFolder != null &&
        _created.any((s) => s.questFolder == questFolder)) {
      throw const WebworkAiSessionException(
          'A session is already bound to that quest folder.');
    }
    final session = WebworkAiSessionInfo(
      id: webworkAiSessionIdFor(label, taken: {for (final s in sessions) s.id}),
      name: label,
      kind: questFolder == null
          ? WebworkAiSessionKind.internal
          : WebworkAiSessionKind.quest,
      questFolder: questFolder,
    );
    _created.add(session);
    _changed();
    return _write().then((_) => session);
  }

  /// Gives the user's session [id] the label [name]. Its id, and so its
  /// files, stay as they are.
  Future<void> rename(String id, String name) async {
    final label = name.trim();
    final i = _created.indexWhere((s) => s.id == id);
    if (i == -1 || label.isEmpty || _created[i].name == label) return;
    _created[i] = _created[i].renamed(label);
    _changed();
    await _write();
  }

  /// Removes the user's session [id]. A built-in session cannot be removed.
  /// A gesture that ran in it runs in the built-in session again.
  Future<void> remove(String id) async {
    final i = _created.indexWhere((s) => s.id == id);
    if (i == -1) return;
    _created.removeAt(i);
    if (_actionSession == id) _actionSession = webworkAiDefaultSession;
    if (_agentSession == id) _agentSession = webworkAiChatSession;
    _changed();
    await _write();
  }

  /// The user-created sessions as stored.
  List<Object?> encode() => [for (final s in _created) s.encode()];

  /// Takes the sessions read from the device settings, without writing them
  /// back. Entries that are not a session are dropped.
  void adopt(List<Object?>? stored) {
    _created
      ..clear()
      ..addAll([
        for (final value in stored ?? const [])
          ?WebworkAiSessionInfo.decode(value),
      ]);
    _changed();
  }

  void _require(String id) {
    if (byId(id) == null) {
      throw WebworkAiSessionException('There is no AI session "$id".');
    }
  }

  Future<void> _write() async {
    await persist?.call(encode());
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void dispose() => unawaited(_changes.close());
}

/// A session id made from [name] (§12.1): lower case, letters, digits and
/// `-`, starting with a letter, at most 32 characters, and none of [taken]
/// or the reserved ids — a number is appended where it would be.
String webworkAiSessionIdFor(String name, {Set<String> taken = const {}}) {
  var base = name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (base.isEmpty || !RegExp(r'^[a-z]').hasMatch(base)) base = 's-$base';
  base = base.replaceAll(RegExp(r'-+$'), '');
  if (base.length > 32) {
    base = base.substring(0, 32).replaceAll(RegExp(r'-+$'), '');
  }
  bool free(String id) =>
      !taken.contains(id) && !webworkAiReservedSessionIds.contains(id);
  if (free(base)) return base;
  for (var n = 2;; n++) {
    final suffix = '-$n';
    final stem = base.length + suffix.length > 32
        ? base.substring(0, 32 - suffix.length).replaceAll(RegExp(r'-+$'), '')
        : base;
    final id = '$stem$suffix';
    if (free(id)) return id;
  }
}
