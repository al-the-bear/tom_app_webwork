import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/error/error.dart';
import 'package:crypto/crypto.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import 'script_worker.dart';

/// The content hash a [WebworkScriptSource] carries.
///
/// It lives here rather than in core because core is deliberately crypto-free
/// (`sourceHash` is *supplied* to it). One implementation, so the §6.1 cache key
/// and the §7.6 audit record's `sourceHash` are the same string for the same
/// program — a second spelling would make a run's record fail to match the
/// program it ran.
String webworkScriptSourceHash(String source) =>
    sha256.convert(utf8.encode(source)).toString();

/// The D32 §4.1 [WebworkScriptHost], over the D4rt interpreter.
///
/// This is the only class in the product that names an interpreter (arc §5
/// rule 4, enforced at source level by `tool/package_seams.dart`).
///
/// ## The shape of a run
///
/// 1. Permissions resolve **once**, at the top of [run], from three inputs the
///    caller cannot vary independently (§4.3.2). Everything downstream reads the
///    resolved set; nothing re-derives it, so the run and its record cannot
///    disagree about what was permitted.
/// 2. The document opens **one** group, and the whole run happens inside it
///    (§3.1). A run that fails, times out or is cancelled rolls back
///    newest-first and pushes no undo entry — that is
///    [WebworkDocument.runGroupAsync]'s contract, not something re-implemented
///    here.
/// 3. The interpreter runs in a worker isolate against a replica, streaming its
///    writes back as commands (see `script_worker.dart` for why it must).
/// 4. The outcome becomes a [ScriptRunRecord] through
///    [ScriptRunRecord.fromResolution], which is the only constructor that takes
///    a resolution — so a record cannot be minted that claims a permission set
///    the run did not have.
///
/// A script's own failure is a **value**, never a throw (§3.3 rule 4). [run]
/// throwing means the *host* failed, which is a different thing and should not
/// be caught by the same handler.
class WebworkD4rtScriptHost implements WebworkScriptHost {
  /// The §6.2 mutation budget: how many document mutations one run may apply
  /// before it is stopped.
  ///
  /// A budget rather than no limit because a runaway loop that mutates is worse
  /// than one that spins — the spin ends at the timeout with nothing to undo,
  /// while the mutations have to be rolled back one at a time.
  final int mutationBudget;

  /// Cache of [analyze] results, keyed on `sourceHash` (§6.1).
  ///
  /// This is **not** the AST cache §6.1 describes, and the difference is
  /// structural rather than an omission. An AST is not sendable, and §6.2 puts
  /// the interpreter in a worker isolate that is spawned per run and killed at
  /// the deadline — so there is no process in which a parsed unit both survives
  /// a run and is reachable by the next one. Caching the *analysis*, which is a
  /// list of plain values, is the part of §6.1 this arrangement can honour. The
  /// rest waits on a resident worker (woneprpc103).
  final Map<String, WebworkScriptAnalysis> _analyses = {};

  /// Where the §7.6 audit line goes (D3 §7).
  ///
  /// The **host** logs it, not the caller. §7.6 calls the record an audit, and
  /// an audit that happens only when the caller remembers to ask for it is a
  /// report rather than an audit. The host is also the only place that holds a
  /// record before anyone else does, so there is exactly one site to write.
  ///
  /// Defaults to the discard sink, so a build that binds no diagnostics needs no
  /// null check here and no ceremony at its call sites.
  final WebworkDiagnostics diagnostics;

  final Uuid _uuid;

  WebworkD4rtScriptHost({
    this.mutationBudget = 100000,
    this.diagnostics = const WebworkNullDiagnostics(),
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    final resolution = resolveScriptPermissions(
      profile: run.profile,
      settings: run.settings,
      document: run.document.scriptingPermissions,
    );
    final permissions = resolution.resolved;

    final runId = _uuid.v4();
    final startedAt = DateTime.now().toUtc();
    final stopwatch = Stopwatch()..start();
    final sink = WebworkLocalDomSink(run.document, budget: mutationBudget);

    Object? value;
    WebworkScriptError? error;
    var status = ScriptRunStatus.ok;

    try {
      // The label carries the run id because the undo history has no ids of its
      // own — `WebworkUndoStack` pushes entries keyed by label. That is what
      // lets `undoEntryId` below point at something a reader can find.
      value = await run.document.runGroupAsync(
        'Script run $runId',
        () => _execute(run, permissions, sink),
      );
    } on _ScriptFailure catch (failure) {
      status = failure.status;
      error = failure.error;
    } catch (e) {
      status = ScriptRunStatus.failed;
      error = WebworkScriptError(e.toString(), kind: e.runtimeType.toString());
    }
    stopwatch.stop();

    final result = WebworkScriptResult(
      record: ScriptRunRecord.fromResolution(
        resolution,
        runId: runId,
        startedAt: startedAt,
        sourceHash: run.source.sourceHash,
        status: status,
        elapsed: stopwatch.elapsed,
        sectionId: run.source.sectionId,
        // What the run *applied*, including a run that then rolled back. The
        // count is what the budget meters, and reporting zero for a failed run
        // would hide the case the budget exists for.
        mutationCount: sink.mutationCount,
        // Only a run that survived left an entry: a rollback records nothing.
        undoEntryId: status == ScriptRunStatus.ok && sink.mutationCount > 0
            ? runId
            : null,
        failureReason: error?.message,
      ),
      value: value,
      error: error,
    );
    webworkLogScriptRun(diagnostics, result);
    return result;
  }

  /// Spawns the worker, replays its writes, and stops it at the first of
  /// completion, failure, cancellation or the deadline.
  ///
  /// Throws [_ScriptFailure] for anything that is not a clean finish, because
  /// the enclosing group rolls back on a throw and on nothing else.
  Future<Object?> _execute(
    WebworkScriptRun run,
    ScriptPermissions permissions,
    WebworkLocalDomSink sink,
  ) async {
    final fromWorker = ReceivePort();
    final onError = ReceivePort();
    final onExit = ReceivePort();
    final done = Completer<Map<String, Object?>>();

    void fail(ScriptRunStatus status, WebworkScriptError error) {
      if (!done.isCompleted) done.completeError(_ScriptFailure(status, error));
    }

    fromWorker.listen((message) {
      final parts = message as List<Object?>;
      switch (parts[0]) {
        case WebworkScriptMessage.command:
          try {
            sink.apply(WebworkDomCommand.fromMap(parts[1]! as Map));
          } catch (e) {
            // The owner rejected a write the replica accepted. That is a bug in
            // one of the two, not a script error — but it is still a failed run,
            // and the group must roll back what did land.
            fail(
              ScriptRunStatus.failed,
              WebworkScriptError(
                'The document rejected a script write: $e',
                kind: e.runtimeType.toString(),
              ),
            );
          }
        case WebworkScriptMessage.done:
          if (!done.isCompleted) {
            done.complete(Map<String, Object?>.from(parts[1]! as Map));
          }
      }
    });
    onError.listen((message) {
      final parts = message as List<Object?>;
      fail(
        ScriptRunStatus.failed,
        WebworkScriptError('${parts.first}', kind: 'isolate'),
      );
    });
    onExit.listen((_) {
      // Only reachable when the worker died without reporting — a crash, or an
      // `exit()` from a dcli-reachable path. Without this the run would hang
      // until its deadline and be reported as a timeout, which is the wrong
      // diagnosis.
      fail(
        ScriptRunStatus.failed,
        const WebworkScriptError(
          'The script isolate exited without reporting a result.',
          kind: 'isolate',
        ),
      );
    });
    unawaited(run.cancellation.whenCancelled.then((reason) {
      fail(
        ScriptRunStatus.cancelled,
        WebworkScriptError(reason, kind: 'cancelled'),
      );
    }));

    final isolate = await Isolate.spawn(
      webworkScriptWorkerMain,
      [
        fromWorker.sendPort,
        WebworkScriptRequest(
          // Encoded through `SectionCodec`, which withholds a password
          // section's body (format §7.6) — so no password content crosses into
          // the interpreter's isolate at all. §5's exclusion holds here by the
          // shape of the snapshot, not by a check the worker could skip.
          snapshot: webworkEncodeDocumentSnapshot(run.document),
          source: run.source.source,
          entryPoint: run.source.entryPoint,
          arguments: run.arguments,
          dcliBridges: permissions.dcliBridges,
          budget: mutationBudget,
        ).toMap(),
      ],
      onError: onError.sendPort,
      onExit: onExit.sendPort,
      debugName: 'webwork-script',
    );

    try {
      final outcome = await done.future.timeout(
        permissions.timeout,
        onTimeout: () => throw _ScriptFailure(
          ScriptRunStatus.timedOut,
          WebworkScriptError(
            'The script exceeded its ${permissions.timeout.inMilliseconds}ms '
            'deadline.',
            kind: 'timeout',
          ),
        ),
      );
      final status = ScriptRunStatus.values
          .firstWhere((s) => s.name == outcome['status']);
      if (status != ScriptRunStatus.ok) {
        final raw = outcome['error'] as Map?;
        throw _ScriptFailure(
          status,
          WebworkScriptError(
            raw?['message'] as String? ?? 'The script failed.',
            line: raw?['line'] as int?,
            kind: raw?['kind'] as String?,
          ),
        );
      }
      return outcome['value'];
    } finally {
      // Kill *and* close before the throw leaves this frame. The order is
      // load-bearing: the enclosing group's rollback runs after `_execute`
      // returns, so a command still in the port would otherwise be applied
      // after the rollback had already reversed everything else.
      isolate.kill(priority: Isolate.immediate);
      fromWorker.close();
      onError.close();
      onExit.close();
    }
  }

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async {
    final cached = _analyses[source.sourceHash];
    if (cached != null) return cached;

    // A **syntactic** check, and it says so. Resolving a Webwork script's types
    // would mean resolving `package:webwork/webwork.dart`, which exists only as
    // a bridge registration — there is no source for an analyzer to read. D33 §3
    // gives the *editor* a real `AnalysisDriver` over a summary bundle; this is
    // the cheap gate in front of a run, not a second implementation of that.
    final parsed = parseString(
      content: source.source,
      throwIfDiagnostics: false,
    );
    final analysis = WebworkScriptAnalysis([
      for (final diagnostic in parsed.errors)
        if (diagnostic.diagnosticCode.severity == DiagnosticSeverity.ERROR)
          WebworkScriptError(
            diagnostic.message,
            line: parsed.lineInfo.getLocation(diagnostic.offset).lineNumber,
            kind: diagnostic.diagnosticCode.lowerCaseName,
          ),
    ]);
    _analyses[source.sourceHash] = analysis;
    return analysis;
  }
}

/// A run that ended badly, on its way out through the group.
///
/// Private, and thrown rather than returned, for one reason: a group rolls back
/// when its body throws and only then. Carrying the status on the exception is
/// what lets `timedOut`, `cancelled` and `failed` share one rollback path
/// instead of three.
class _ScriptFailure implements Exception {
  final ScriptRunStatus status;
  final WebworkScriptError error;

  _ScriptFailure(this.status, this.error);

  @override
  String toString() => '_ScriptFailure(${status.name}: ${error.message})';
}
