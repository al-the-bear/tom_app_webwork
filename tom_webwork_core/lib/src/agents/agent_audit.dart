/// The D35 §6 audit trail: the D31 §4 entry, the append-only log it goes into,
/// and the per-call recording that fills it.
///
/// **One entry shape, not a second log.** `WebworkAuditEntry` is D31 §4's
/// shape with the four fields D35 §6.2 adds for the script path (plus
/// [WebworkAuditEntry.documentLocator], which the §6.3 viewer filters by and
/// the D31 shape had no field for). Every presentation — the script-facing
/// agents corpus now, the D35 §7 ones later, a wave-4 network one after that —
/// writes this shape, because every presentation reaches the tools through
/// [WebworkAgentTool.call] and that is where the recording is made.
///
/// **Where the writes are seen.** A tool call's mutations are observed at
/// [webworkApplyDomCommand], the one function every DOM write runs through on
/// both sides of the isolate boundary, through a zone value the recording
/// installs for exactly the duration of its call. So an observation cannot
/// leak into a concurrent call's recording, and an agent-initiated script run
/// — whose writes the owner replays inside the caller's zone — is observed by
/// the call that started it, one entry per mutation, with no second route.
///
/// **Privacy (D13 §4 rule 3).** An entry holds operations, ids, digests, sizes
/// and reasons. It has no field that could hold section content, script
/// source, script output or a credential, which is how the rule is kept: not
/// by filtering what a writer passed, but by there being nowhere to pass it.
library;

import 'dart:async';
import 'dart:convert';

import '../scripting/dom_command.dart';
import '../store/bundle_medium.dart';
import 'agent_tool.dart';

/// Which surface a call arrived on (D31 §4 `entry`). Wave 1 constructs
/// [agent] (an in-process native call) and [mcp] (the in-process MCP
/// surface); [rest] is D31's wave-4 value, present so it slots in with no
/// widening.
enum WebworkAuditEntryPoint {
  agent('agent'),
  mcp('mcp'),
  rest('rest');

  const WebworkAuditEntryPoint(this.wire);

  final String wire;

  static WebworkAuditEntryPoint parse(String wire) => values.firstWhere(
    (v) => v.wire == wire,
    orElse: () => throw FormatException('Unknown audit entry point "$wire"'),
  );
}

/// What became of the operation an entry records (D35 §6.2).
enum WebworkAuditOutcome {
  applied('applied'),
  denied('denied'),

  /// Applied, then reversed because the run it belonged to failed. The record
  /// of the attempt is kept (§6.3).
  rolledBack('rolled-back'),

  /// The gate passed and the operation did not complete, with nothing to
  /// reverse.
  failed('failed');

  const WebworkAuditOutcome(this.wire);

  final String wire;

  static WebworkAuditOutcome parse(String wire) => values.firstWhere(
    (v) => v.wire == wire,
    orElse: () => throw FormatException('Unknown audit outcome "$wire"'),
  );
}

/// The true deny reason for a password section (D35 §4.3): recorded here even
/// though the caller was told `E_NOT_FOUND` or `E_SUBTREE_NOT_FULLY_VISIBLE`.
const webworkAuditPasswordExcluded = 'password-excluded';

/// One audited operation — the D31 §4 shape with the D35 §6.2 additions.
final class WebworkAuditEntry {
  /// Monotonic across the log. Assigned by [WebworkAuditLog.append]; an entry
  /// made before it is appended carries its position in the call instead.
  final int opId;

  /// The D2 operation kind (a [WebworkDomCommandKind] name) for a mutation,
  /// the tool name otherwise.
  final String op;

  /// The section UUID, or the document locator for a document-level call;
  /// null for a call that named neither.
  final String? targetId;

  /// The document the call reached, when it named or resolved one.
  final String? documentLocator;

  final WebworkAuditEntryPoint entry;

  /// The invocation id (D35 §5.1) — in-process there is no token to name.
  final String scopeId;

  final bool allowed;

  /// Present iff not [allowed]: the **true** reason.
  final String? denyReason;

  /// For a denial by the D31 §2.2 guard: the gate that refused it, 1–4 in
  /// the fixed order (1 password exclusion, 2 write, 3 type, 4 id). Null for
  /// a refusal no gate made (an invalid argument, an AI-off document) and for
  /// everything allowed.
  final int? gate;

  /// The mutation's position in the invocation's undo chain; -1 for a read, a
  /// denial, and a mutation that was rolled back (there is nothing left to
  /// undo).
  final int undoRef;

  final DateTime appliedAt;

  /// The §3 tool that produced the entry.
  final String toolName;

  /// For a script run: the D33 section executed — never its source.
  final String? scriptSectionId;

  /// For a script run: the SHA-256 of the source that ran, so a later edit
  /// to the section is detectable.
  final String? scriptSourceSha256;

  final WebworkAuditOutcome outcome;

  /// For the terminal entry of a script run.
  final int? mutationCount;

  /// For the terminal entry of a script run: the size of the output it
  /// produced, never the output.
  final int? logBytes;

  const WebworkAuditEntry({
    this.opId = 0,
    required this.op,
    required this.targetId,
    this.documentLocator,
    required this.entry,
    required this.scopeId,
    required this.allowed,
    this.denyReason,
    this.gate,
    this.undoRef = -1,
    required this.appliedAt,
    required this.toolName,
    this.scriptSectionId,
    this.scriptSourceSha256,
    required this.outcome,
    this.mutationCount,
    this.logBytes,
  })  : assert(allowed == (denyReason == null)),
        assert(gate == null || !allowed);

  WebworkAuditEntry _with({
    int? opId,
    WebworkAuditOutcome? outcome,
    int? undoRef,
  }) => WebworkAuditEntry(
    opId: opId ?? this.opId,
    op: op,
    targetId: targetId,
    documentLocator: documentLocator,
    entry: entry,
    scopeId: scopeId,
    allowed: allowed,
    denyReason: denyReason,
    gate: gate,
    undoRef: undoRef ?? this.undoRef,
    appliedAt: appliedAt,
    toolName: toolName,
    scriptSectionId: scriptSectionId,
    scriptSourceSha256: scriptSourceSha256,
    outcome: outcome ?? this.outcome,
    mutationCount: mutationCount,
    logBytes: logBytes,
  );

  /// This entry as a mutation that its run then reversed. A read, a denial
  /// and anything not applied are unchanged — only an applied mutation has
  /// something to reverse.
  WebworkAuditEntry asRolledBack() =>
      outcome == WebworkAuditOutcome.applied && undoRef >= 0
      ? _with(outcome: WebworkAuditOutcome.rolledBack, undoRef: -1)
      : this;

  Map<String, Object?> toMap() => {
    'opId': opId,
    'op': op,
    'targetId': ?targetId,
    'documentLocator': ?documentLocator,
    'entry': entry.wire,
    'scopeId': scopeId,
    'allowed': allowed,
    'denyReason': ?denyReason,
    'gate': ?gate,
    'undoRef': undoRef,
    'appliedAt': appliedAt.toUtc().toIso8601String(),
    'toolName': toolName,
    'scriptSectionId': ?scriptSectionId,
    'scriptSourceSha256': ?scriptSourceSha256,
    'outcome': outcome.wire,
    'mutationCount': ?mutationCount,
    'logBytes': ?logBytes,
  };

  factory WebworkAuditEntry.fromMap(Map<Object?, Object?> map) =>
      WebworkAuditEntry(
        opId: map['opId']! as int,
        op: map['op']! as String,
        targetId: map['targetId'] as String?,
        documentLocator: map['documentLocator'] as String?,
        entry: WebworkAuditEntryPoint.parse(map['entry']! as String),
        scopeId: map['scopeId']! as String,
        allowed: map['allowed']! as bool,
        denyReason: map['denyReason'] as String?,
        gate: map['gate'] as int?,
        undoRef: map['undoRef']! as int,
        appliedAt: DateTime.parse(map['appliedAt']! as String),
        toolName: map['toolName']! as String,
        scriptSectionId: map['scriptSectionId'] as String?,
        scriptSourceSha256: map['scriptSourceSha256'] as String?,
        outcome: WebworkAuditOutcome.parse(map['outcome']! as String),
        mutationCount: map['mutationCount'] as int?,
        logBytes: map['logBytes'] as int?,
      );

  @override
  String toString() =>
      'WebworkAuditEntry#$opId($toolName/$op '
      '${targetId ?? '-'} ${outcome.wire}'
      '${denyReason == null ? '' : ' $denyReason'}'
      '${gate == null ? '' : ' gate $gate'})';
}

/// The §6.3 viewer's three filters, over an entry list.
List<WebworkAuditEntry> webworkFilterAudit(
  Iterable<WebworkAuditEntry> entries, {
  String? scopeId,
  String? documentLocator,
  WebworkAuditOutcome? outcome,
}) => [
  for (final entry in entries)
    if ((scopeId == null || entry.scopeId == scopeId) &&
        (documentLocator == null || entry.documentLocator == documentLocator) &&
        (outcome == null || entry.outcome == outcome))
      entry,
];

/// The append-only audit log (D31 §4, D35 §6.1).
///
/// [append] is **synchronous**: a tool call from a script is synchronous
/// (`D4rt.execute` is), and a trail that needed an `await` would either block
/// that call or be skipped by it. Persistence follows asynchronously, in
/// append order; [flush] waits for it.
///
/// Retention is by age: an entry older than [retention] is dropped from
/// [entries] and from storage. There is no other way out of the log.
abstract class WebworkAuditLog {
  WebworkAuditLog({
    Duration retention = defaultRetention,
    DateTime Function()? clock,
  })  : _retention = retention,
        clock = clock ?? (() => DateTime.now().toUtc());

  static const defaultRetention = Duration(days: 90);

  /// How long an entry is kept — the D35 §10 `agentTools.auditRetention`.
  Duration get retention => _retention;
  Duration _retention;

  final DateTime Function() clock;

  /// Adopts a new retention, dropping what it no longer covers — from
  /// [entries] at once and from storage as soon as earlier writes have
  /// landed. Settings are read after the log is open, so this is how the
  /// configured value arrives.
  void applyRetention(Duration value) {
    if (value == _retention) return;
    _retention = value;
    _prune();
    pruneStorage();
  }

  /// Deletes from storage what [retention] no longer covers.
  void pruneStorage() {}

  final List<WebworkAuditEntry> _entries = [];
  int _lastOpId = 0;
  final StreamController<List<WebworkAuditEntry>> _appended =
      StreamController.broadcast(sync: true);

  /// Every retained entry, oldest first.
  List<WebworkAuditEntry> get entries => List.unmodifiable(_entries);

  /// Each appended batch, as it lands — what a viewer repaints from.
  Stream<List<WebworkAuditEntry>> get appended => _appended.stream;

  /// Appends [batch] in order, numbering it after everything already in the
  /// log, and answers the entries as stored.
  List<WebworkAuditEntry> append(Iterable<WebworkAuditEntry> batch) {
    final stored = [for (final entry in batch) entry._with(opId: ++_lastOpId)];
    if (stored.isEmpty) return stored;
    _entries.addAll(stored);
    _prune();
    persist(stored);
    if (!_appended.isClosed) _appended.add(stored);
    return stored;
  }

  /// Waits until every appended batch has been handed to storage.
  Future<void> flush() async {}

  /// Stores [batch]. Called once per [append], in order.
  void persist(List<WebworkAuditEntry> batch) {}

  void _adopt(Iterable<WebworkAuditEntry> loaded) {
    _entries.addAll(loaded);
    _entries.sort((a, b) => a.opId.compareTo(b.opId));
    for (final entry in _entries) {
      if (entry.opId > _lastOpId) _lastOpId = entry.opId;
    }
    _prune();
  }

  void _prune() {
    final cutoff = clock().subtract(retention);
    _entries.removeWhere((e) => e.appliedAt.isBefore(cutoff));
  }

  Future<void> dispose() async {
    await flush();
    await _appended.close();
  }
}

/// An audit log kept for the life of the process — for a build with nowhere
/// device-local to write, and for tests.
final class WebworkMemoryAuditLog extends WebworkAuditLog {
  WebworkMemoryAuditLog({super.retention, super.clock});
}

/// The audit stream of the device-local journal (D35 §6.1): its own
/// [WebworkBundleMedium], one file per appended batch, filed under the UTC day it was
/// written (`<yyyy-mm-dd>/<µs>-<instance>-<n>.json`).
///
/// **One file per batch, never a rewrite** — the shape the annotation queue
/// arrived at when two appenders numbering from a shared file lost a write:
/// an append writes one new file and reads nothing. The day folders are the
/// rotation, and [retention] deletes whole days.
///
/// The medium should be dedicated to the stream: [open] lists it, and a
/// medium shared with a cache would make that listing the size of the cache.
final class WebworkMediumAuditLog extends WebworkAuditLog {
  WebworkMediumAuditLog._(this.medium, {super.retention, super.clock});

  final WebworkBundleMedium medium;

  Future<void> _pending = Future.value();
  late final String _instance = (clock().microsecondsSinceEpoch % 0xfffff)
      .toRadixString(16);
  int _counter = 0;

  /// Opens the stream over [medium]: reads what is retained, deletes what is
  /// not, and continues numbering after the highest `opId` found.
  ///
  /// A file that does not parse is skipped rather than failing the open — the
  /// trail is written by this code alone, so an unreadable file is a torn
  /// write, and refusing to start the agent surface over it would turn one
  /// lost batch into none being recorded at all.
  static Future<WebworkMediumAuditLog> open(
    WebworkBundleMedium medium, {
    Duration retention = WebworkAuditLog.defaultRetention,
    DateTime Function()? clock,
  }) async {
    final log = WebworkMediumAuditLog._(
      medium,
      retention: retention,
      clock: clock,
    );
    await log._deleteExpired();
    final loaded = <WebworkAuditEntry>[];
    for (final path in await medium.listFiles()) {
      if (!path.endsWith('.json')) continue;
      try {
        final raw = jsonDecode(await medium.readString(path));
        for (final map in (raw as Map)['entries'] as List) {
          loaded.add(WebworkAuditEntry.fromMap(map as Map));
        }
      } on Object {
        continue;
      }
    }
    log._adopt(loaded);
    return log;
  }

  static String _day(DateTime at) =>
      at.toUtc().toIso8601String().substring(0, 10);

  @override
  void persist(List<WebworkAuditEntry> batch) {
    final at = clock();
    final key =
        '${_day(at)}/'
        '${at.microsecondsSinceEpoch.toString().padLeft(17, '0')}-'
        '$_instance-${_counter++}.json';
    final body = jsonEncode({
      'version': 1,
      'entries': [for (final entry in batch) entry.toMap()],
    });
    _pending = _pending.then((_) => medium.writeString(key, body));
  }

  @override
  Future<void> flush() => _pending;

  @override
  void pruneStorage() => _pending = _pending.then((_) => _deleteExpired());

  /// Deletes every day folder older than the retention cutoff — whole days,
  /// because a day is the unit the stream is filed under.
  Future<void> _deleteExpired() async {
    final cutoff = _day(clock().subtract(retention));
    for (final path in await medium.listFiles()) {
      if (path.split('/').first.compareTo(cutoff) < 0) {
        await medium.delete(path);
      }
    }
  }
}

// ---------------------------------------------------------------------------
// the per-call recording
// ---------------------------------------------------------------------------

/// What an agent-initiated script run reports to the call that started it
/// (§6.3): the section, the digest of what ran, how it ended, and sizes.
final class WebworkAuditScriptRun {
  final String sectionId;
  final String? sourceSha256;

  /// [WebworkAuditOutcome.applied], [WebworkAuditOutcome.rolledBack] or
  /// [WebworkAuditOutcome.failed].
  final WebworkAuditOutcome outcome;
  final int mutationCount;
  final int logBytes;

  const WebworkAuditScriptRun({
    required this.sectionId,
    required this.sourceSha256,
    required this.outcome,
    required this.mutationCount,
    required this.logBytes,
  });
}

/// Marks where a script run's mutations begin in the tool call it runs under.
/// A no-op outside one.
void webworkAuditScriptRunStarted() =>
    (Zone.current[_recordingKey] as WebworkAuditRecording?)
        ?._scriptRunStarted();

/// Tells the tool call running now which document it reached. A no-op outside
/// one.
void webworkAuditDocumentResolved(String locator) =>
    (Zone.current[_recordingKey] as WebworkAuditRecording?)?._locator ??=
        locator;

/// Reports a script run to the tool call it runs under. A no-op outside one.
void webworkAuditScriptRun(WebworkAuditScriptRun run) =>
    (Zone.current[_recordingKey] as WebworkAuditRecording?)?._scriptRun(run);

/// Runs [body] as calls arriving on [entry]: every §6 entry a tool call made
/// inside it records carries that `entry` (D35 §6.2).
///
/// **The presentation stamps it, not the caller.** The surface a call arrives
/// on is a property of the presentation, so `WebworkInProcessMcpServer` wraps
/// its own dispatch in this, and a context cannot be built that would make an
/// MCP call record as a native one. Outside any presentation — a script's
/// agents corpus — calls record as [WebworkAuditEntryPoint.agent].
T webworkAuditEntering<T>(WebworkAuditEntryPoint entry, T Function() body) =>
    runZoned(body, zoneValues: {_entryPointKey: entry});

/// Tells the tool call running now that its writes are **one** group: if the
/// call fails, every write it made was rolled back, not only a script run's
/// (D35 §3.3, `webwork_create_script_section` with `run: true`). A no-op
/// outside one.
void webworkAuditCallIsOneGroup() =>
    (Zone.current[_recordingKey] as WebworkAuditRecording?)?._oneGroup = true;

/// Runs [body] so that no DOM write it makes is attributed to an enclosing
/// tool call — for a path that reports its own writes differently.
T webworkAuditUnobserved<T>(T Function() body) =>
    runZoned(body, zoneValues: {webworkDomCommandObserverKey: null});

const _recordingKey = #webworkAuditRecording;
const _entryPointKey = #webworkAuditEntryPoint;

/// One tool call's audit entries, collected while the call runs and appended
/// as one batch when it ends — applied, denied or failed.
final class WebworkAuditRecording {
  WebworkAuditRecording._(this._tool, this._context, Map<String, Object?> raw)
    : _target = _targetOf(raw),
      _locator = raw['documentLocator'] is String
          ? raw['documentLocator']! as String
          : null,
      _entryPoint =
          Zone.current[_entryPointKey] as WebworkAuditEntryPoint? ??
          WebworkAuditEntryPoint.agent;

  final WebworkAgentTool _tool;
  final WebworkAgentToolContext _context;
  final String? _target;
  final WebworkAuditEntryPoint _entryPoint;
  String? _locator;
  bool _oneGroup = false;
  final List<WebworkAuditEntry> _mutations = [];
  int? _runStart;
  bool _reportedRun = false;

  /// Codes that report work which passed every gate and then did not
  /// complete — a failure, not a denial.
  static const _failures = {
    WebworkAgentErrorCode.scriptFailed,
    WebworkAgentErrorCode.transactionFailed,
  };

  static String? _targetOf(Map<String, Object?> raw) {
    for (final key in const ['sectionId', 'parentId', 'documentLocator']) {
      final value = raw[key];
      if (value is String) return value;
    }
    return null;
  }

  /// Runs [call] as the audited call of [tool], appending the call's entries
  /// to [context]'s log when it ends however it ends.
  static FutureOr<Object?> run(
    WebworkAgentTool tool,
    WebworkAgentToolContext context,
    Map<String, Object?> raw,
    FutureOr<Object?> Function() call,
  ) {
    final recording = WebworkAuditRecording._(tool, context, raw);
    final FutureOr<Object?> result;
    try {
      result = runZoned(
        call,
        zoneValues: {
          _recordingKey: recording,
          webworkDomCommandObserverKey: recording._observe,
        },
      );
    } catch (error) {
      recording._finish(error);
      rethrow;
    }
    if (result is Future<Object?>) {
      return result.then(
        (value) {
          recording._finish(null);
          return value;
        },
        onError: (Object error, StackTrace stack) {
          recording._finish(error);
          Error.throwWithStackTrace(error, stack);
        },
      );
    }
    recording._finish(null);
    return result;
  }

  WebworkAuditEntry _entry({
    required String op,
    required String? target,
    required WebworkAuditOutcome outcome,
    String? denyReason,
    int? gate,
    int undoRef = -1,
    String? scriptSectionId,
    String? scriptSourceSha256,
    int? mutationCount,
    int? logBytes,
  }) => WebworkAuditEntry(
    op: op,
    targetId: target,
    documentLocator: _locator,
    entry: _entryPoint,
    scopeId: _context.invocation.invocationId,
    allowed: denyReason == null,
    denyReason: denyReason,
    gate: gate,
    undoRef: undoRef,
    appliedAt: _context.audit.clock(),
    toolName: _tool.name,
    scriptSectionId: scriptSectionId,
    scriptSourceSha256: scriptSourceSha256,
    outcome: outcome,
    mutationCount: mutationCount,
    logBytes: logBytes,
  );

  void _observe(WebworkDomCommand command) {
    final args = command.args;
    String? target;
    for (final key in const ['id', 'sectionId', 'parentId', 'fromParentId']) {
      if (args[key] is String) {
        target = args[key]! as String;
        break;
      }
    }
    _mutations.add(
      _entry(
        op: command.kind.name,
        target: target,
        outcome: WebworkAuditOutcome.applied,
        undoRef: _context.nextUndoRef(),
      ),
    );
  }

  void _scriptRunStarted() => _runStart = _mutations.length;

  void _scriptRun(WebworkAuditScriptRun run) {
    // The run's mutations are the ones observed since it started — an
    // authoring call's own create precedes them and is not part of the run.
    final start = _runStart ?? _mutations.length;
    _runStart = null;
    _reportedRun = true;
    var mutations = _mutations.sublist(start);
    if (run.outcome != WebworkAuditOutcome.applied) {
      mutations = [for (final entry in mutations) entry.asRolledBack()];
    }
    WebworkAuditEntry framing({int? mutationCount, int? logBytes}) => _entry(
      op: _tool.name,
      target: run.sectionId,
      outcome: run.outcome,
      scriptSectionId: run.sectionId,
      scriptSourceSha256: run.sourceSha256,
      mutationCount: mutationCount,
      logBytes: logBytes,
    );
    // §6.3: the run, then one entry per mutation, then the terminal outcome.
    _mutations
      ..removeRange(start, _mutations.length)
      ..add(framing())
      ..addAll(mutations)
      ..add(framing(mutationCount: run.mutationCount, logBytes: run.logBytes));
  }

  void _finish(Object? error) {
    var batch = List.of(_mutations);
    if (error != null && _oneGroup) {
      // The call's group rolled back, so nothing it wrote survived.
      batch = [for (final entry in batch) entry.asRolledBack()];
    }
    if (error is WebworkAgentToolException && _failures.contains(error.code)) {
      // The gate passed and the work did not complete. A script run has
      // already said so in its terminal entry; anything else says it here.
      if (!_reportedRun) {
        batch.add(
          _entry(
            op: _tool.name,
            target: _target,
            outcome: WebworkAuditOutcome.failed,
          ),
        );
      }
    } else if (error is WebworkAgentToolException) {
      batch.add(
        _entry(
          op: _tool.name,
          target: _target,
          outcome: WebworkAuditOutcome.denied,
          denyReason: error.auditReason,
          gate: error.gate?.number,
        ),
      );
    } else if (error != null) {
      batch.add(
        _entry(
          op: _tool.name,
          target: _target,
          outcome: WebworkAuditOutcome.failed,
        ),
      );
    } else if (batch.isEmpty) {
      batch.add(
        _entry(
          op: _tool.name,
          target: _target,
          outcome: WebworkAuditOutcome.applied,
        ),
      );
    }
    _context.audit.append(batch);
  }
}
