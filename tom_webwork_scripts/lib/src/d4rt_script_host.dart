import 'dart:async';
import 'dart:isolate';

import 'package:meta/meta.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/error/error.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import 'script_worker.dart';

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
/// 3. The interpreter runs in a **resident** worker isolate against a replica,
///    streaming its writes back as commands (see `script_worker.dart` for why
///    it must, and for what residency costs). Runs are serialized: `D4rt.execute`
///    is synchronous, so a worker serves one at a time whatever the host does,
///    and queueing them here is the difference between that being a property and
///    being an accident.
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
  @visibleForTesting
  final int mutationBudget;

  /// Cache of [analyze] results, keyed on `sourceHash` (§6.1).
  ///
  /// The **analysis** cache, on this side of the port. The parsed-AST cache
  /// §6.1 requires lives in the resident worker, which is where the interpreter
  /// that runs a program is (see `WebworkResidentScriptWorker`); this host
  /// reports its effect through [programParseCount].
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
  final TomDiagnostics diagnostics;

  final Uuid _uuid;

  /// The resident worker, or null when none is up. A future rather than the
  /// worker itself so two runs that start together share one spawn.
  Future<_Worker>? _workerFuture;

  /// The run whose commands the port listener is allowed to apply.
  _CurrentRun? _current;

  /// The tail of the serialized run queue.
  Future<void> _queue = Future.value();

  /// How many worker isolates this host has spawned.
  ///
  /// The one externally visible fact about residency, and the only way to state
  /// it as a property rather than as a timing: a host that serves ten runs from
  /// one worker reports 1, and one that discards its worker after a timeout
  /// reports 2. Timing would say the same thing far less reliably — the saving
  /// is around half a run, which is milliseconds, and a threshold assertion on
  /// milliseconds is a test that fails on a loaded machine.
  @visibleForTesting
  int get workerSpawnCount => _workerSpawnCount;
  int _workerSpawnCount = 0;

  /// How many runs this host has served whose worker had to **parse** the
  /// source rather than take it from the D32 §6.1 AST cache.
  ///
  /// Summed from the worker's own report on each `done`, so it states the
  /// cache as a property: three runs of one unmodified source report 1. A run
  /// that never reached the worker's parse (a timeout before it, a dead
  /// worker) adds nothing.
  @visibleForTesting
  int get programParseCount => _programParseCount;
  int _programParseCount = 0;

  WebworkD4rtScriptHost({
    this.mutationBudget = 100000,
    this.diagnostics = const TomNullDiagnostics(),
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  @override
  bool get isAvailable => true;

  @override
  Future<WebworkScriptResult> run(WebworkScriptRun run) async {
    final resolution = webworkResolveScriptPermissions(
      profile: run.profile,
      settings: run.settings,
      document: run.document.scriptingPermissions,
    );
    final permissions = resolution.resolved;

    final runId = _uuid.v4();
    final startedAt = DateTime.now().toUtc();
    final stopwatch = Stopwatch()..start();
    final sink = WebworkLocalDomSink(
      run.document,
      budget: _stepBudget(run),
      documentLocator: run.documentLocator,
    );
    // Owned by `run` rather than by `_execute`, so a run that **failed** still
    // reports what it printed before it did — which is the commonest reason
    // anybody reads a transcript at all.
    final transcript = _Transcript();

    Object? value;
    WebworkScriptError? error;
    var status = ScriptRunStatus.ok;

    try {
      // D33 §5.6: "one undo entry, **labelled with the script section's
      // headline**". The label is what a person reads in a history, so it names
      // the thing they ran rather than an id only a log can use — and the id is
      // not lost, it is on the record as `runId`.
      //
      // A run with no section behind it is not a C9 run at all: D34's lowered
      // formulas and a host-synthesized program both arrive with
      // `sectionId: null`, and §5.6 says nothing about them. They keep a
      // generic label rather than borrowing a headline they do not have.
      value = await run.document.runGroupAsync(
        _undoLabel(run),
        () => _execute(runId, run, permissions, sink, transcript),
      );
    } on _ScriptFailure catch (failure) {
      status = failure.status;
      error = failure.error;
    } catch (e) {
      status = ScriptRunStatus.failed;
      error = WebworkScriptError(e.toString(), kind: e.runtimeType.toString());
    }
    // The run's own time: the save below is the owner's act, not the run's.
    stopwatch.stop();

    // D32 §2.2: a save the script asked for is the owner's, performed here —
    // after the group has closed, so what is written is the run's kept state,
    // and never for a run that rolled back. Re-checked against the resolved
    // permissions rather than trusted from the worker: the worker refuses at
    // the call, and the owner does not perform what it would have refused.
    WebworkSaveResult? saved;
    String? saveFailure;
    final save = run.save;
    if (status == ScriptRunStatus.ok &&
        sink.saveRequested &&
        permissions.allowSave &&
        save != null) {
      try {
        saved = await save(run.documentLocator ?? '');
        if (saved == null) saveFailure = 'The document was not saved.';
      } catch (e) {
        saveFailure = '$e';
      }
    }

    final output = transcript.settle();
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
        // Counts, never text (§7.1): the transcript itself rides on the
        // result, which is not what the log is written from.
        outputLines: output.lines.length + output.droppedLines,
        droppedOutputLines: output.droppedLines,
        // Only a run that survived left an entry: a rollback records nothing.
        undoEntryId: status == ScriptRunStatus.ok && sink.mutationCount > 0
            ? runId
            : null,
        // The **log's** copy, which is the first line only: a parse failure's
        // message embeds the whole program, and this field is written to the
        // D3 §7 file (§7.1 logs locators, never contents).
        failureReason: error?.logMessage,
      ),
      value: value,
      error: error,
      output: output,
      sheetShifts: status == ScriptRunStatus.ok ? sink.sheetShifts : const [],
      // A run that did not survive was rolled back by its group, the tool
      // calls' writes with it (§6.3 keeps the record of the attempt).
      agentAudit: status == ScriptRunStatus.ok
          ? List.unmodifiable(transcript.audit)
          : [for (final entry in transcript.audit) entry.asRolledBack()],
      saved: saved,
      saveFailure: saveFailure,
    );
    webworkLogScriptRun(diagnostics, result);
    return result;
  }

  /// The D33 §5.6 undo label for [run].
  ///
  /// Resolved from the document rather than taken as a field, because the
  /// headline is a *current* fact about the section and a caller that passed it
  /// would be passing a copy taken at some earlier moment.
  /// The mutation budget of [run]: the host's, or a tool-driven run's own
  /// when that is tighter (D35 §3.5). Exceeding it aborts and rolls back.
  int _stepBudget(WebworkScriptRun run) {
    final own = run.stepBudget;
    return own != null && own < mutationBudget ? own : mutationBudget;
  }

  /// The deadline of [run]: the resolved permission timeout, or a tool-driven
  /// run's wall-clock budget when that is tighter (D35 §3.5).
  static Duration _timeBudget(
    WebworkScriptRun run,
    ScriptPermissions permissions,
  ) {
    final own = run.timeBudget;
    return own != null && own < permissions.timeout ? own : permissions.timeout;
  }

  static String _undoLabel(WebworkScriptRun run) {
    final sectionId = run.source.sectionId;
    final headline = sectionId == null
        ? null
        : run.document.sections[sectionId]?.headline;
    return headline == null || headline.isEmpty
        ? 'Script run'
        : 'Run "$headline"';
  }

  /// Hands the run to the resident worker, replays its writes, and stops at
  /// the first of completion, failure, cancellation or the deadline.
  ///
  /// Throws [_ScriptFailure] for anything that is not a clean finish, because
  /// the enclosing group rolls back on a throw and on nothing else.
  Future<Object?> _execute(
    String runId,
    WebworkScriptRun run,
    ScriptPermissions permissions,
    WebworkLocalDomSink sink,
    _Transcript transcript,
  ) async {
    // Serialized, and awaited before anything else happens. A second run that
    // arrived mid-flight would interleave its commands with this one's on a
    // shared port, and the worker could not run it concurrently anyway.
    final mine = Completer<void>();
    final earlier = _queue;
    _queue = mine.future;
    await earlier;

    try {
      final worker = await _worker();
      final done = Completer<Map<String, Object?>>();
      // The run's own context, captured here because this is inside the
      // group's body and the port listener is not: it was registered when the
      // worker was spawned, which may have been several runs ago.
      _current = _CurrentRun(
        runId,
        sink,
        // D35 §4.4: an agent-initiated run's writes are checked again on the
        // real document before they apply, not trusted because the worker's
        // proxy accepted them.
        run.profile == ScriptProfile.agent
            ? WebworkScopedDomSink(run.document, sink)
            : sink,
        done,
        run.onOutput,
        transcript,
        Zone.current,
      );
      worker.requests.send(
        WebworkScriptRequest(
          runId: runId,
          // Encoded through `WebworkSectionCodec`, which withholds a password
          // section's body (format §7.6) — so no password content crosses into
          // the interpreter's isolate at all. §5's exclusion holds here by the
          // shape of the snapshot, not by a check the worker could skip.
          snapshot: webworkEncodeDocumentSnapshot(run.document),
          source: run.source.source,
          sourceHash: run.source.sourceHash,
          // D3 §1.2: the machine's settings group sizes the §6.1 cache.
          astCacheCapacity: run.settings.effectiveAstCacheCapacity,
          entryPoint: run.source.entryPoint,
          arguments: run.arguments,
          dcliBridges: permissions.dcliBridges,
          agentsApi: permissions.agentsApi,
          documentLocator: run.documentLocator,
          budget: _stepBudget(run),
          scopedDocument: run.profile == ScriptProfile.agent,
          // D32 §4.2 — the rest of the script's context.
          sectionId: run.source.sectionId,
          currentSheetId: run.currentSheetId,
          openDocuments: run.openDocuments,
          allowSave: permissions.allowSave,
          saveBound: run.save != null,
          profile: run.profile,
          timeoutMs: _timeBudget(run, permissions).inMilliseconds,
        ).toMap(),
      );

      final cancellation = run.cancellation.whenCancelled.then((reason) {
        _fail(
          runId,
          ScriptRunStatus.cancelled,
          WebworkScriptError(reason, kind: 'cancelled'),
          abandonsWorker: true,
        );
      });
      unawaited(cancellation);

      try {
        final deadline = _timeBudget(run, permissions);
        final outcome = await done.future.timeout(
          deadline,
          onTimeout: () => throw _ScriptFailure(
            ScriptRunStatus.timedOut,
            WebworkScriptError(
              'The script exceeded its ${deadline.inMilliseconds}ms '
              'deadline.',
              kind: 'timeout',
            ),
            abandonsWorker: true,
          ),
        );
        transcript.dropped = (outcome['droppedLines'] as int?) ?? 0;
        if (outcome['parsed'] == true) _programParseCount++;
        final status = ScriptRunStatus.values.firstWhere(
          (s) => s.name == outcome['status'],
        );
        if (status != ScriptRunStatus.ok) {
          final raw = outcome['error'] as Map?;
          final kind = raw?['kind'] as String?;
          throw _ScriptFailure(
            status,
            WebworkScriptError(
              raw?['message'] as String? ?? 'The script failed.',
              // D33 §5.4's positions, from whichever producer knows them. A
              // source that would not parse is answered by the parser that
              // lives here — exact offsets through `lineInfo`, where the worker
              // could only have handed over the line numbers d4rt writes into
              // its prose. A runtime failure is answered by the interpreter's
              // own `lastErrorTrace`, which the worker carried over the port.
              frames: kind == 'parse'
                  ? await _parseFrames(run.source)
                  : [
                      for (final frame in raw?['frames'] as List? ?? const [])
                        WebworkScriptFrame.fromMap(frame as Map),
                    ],
              kind: kind,
            ),
          );
        }
        return outcome['value'];
      } on _ScriptFailure catch (failure) {
        // Only an ending that **abandoned** a still-running interpreter
        // discards the worker. A timeout forces it — `D4rt.execute` is
        // synchronous, so a runaway script cannot be asked to stop and the
        // isolate must be killed — and a cancellation, a rejected write or a
        // death are the same situation: nobody can describe the state the
        // interpreter is in, and residency must never be the thing that
        // carries a fault into the next run.
        //
        // A script that merely *failed* is not that. Its exception came back
        // through a clean `done`, so the worker is idle and correct, and
        // respawning would charge a full restart for a typo — the commonest
        // ending there is while somebody is writing a script.
        //
        // `_current` is cleared first: there is no reason to apply a write
        // from a run we have already given up on, and the kill below is
        // awaited, so without this there is a window in which one could land.
        _current = null;
        if (failure.abandonsWorker) await _discardWorker();
        rethrow;
      } finally {
        _current = null;
      }
    } finally {
      mine.complete();
    }
  }

  /// Where [source] fails to parse, innermost-first (D33 §5.4).
  ///
  /// The syntactic analyzer already in front of a run, reused rather than a
  /// second parse of its own — `analyze` caches by source hash, so a failed run
  /// pays for one parse whether or not it had already been analysed.
  ///
  /// Diagnostics come out in source order, which for a parse failure **is**
  /// innermost-first: the first thing the parser could not read is the thing to
  /// look at, and everything after it is a consequence.
  Future<List<WebworkScriptFrame>> _parseFrames(
    WebworkScriptSource source,
  ) async => (await analyze(source)).errors.map((e) => e.frames.first).toList();

  /// The resident worker, spawned on first use.
  Future<_Worker> _worker() async {
    final existing = _workerFuture;
    if (existing != null) return existing;
    final future = _spawnWorker();
    _workerFuture = future;
    try {
      return await future;
    } catch (_) {
      // A failed spawn must not be cached: the next run would await a future
      // that is already broken and could never recover.
      if (identical(_workerFuture, future)) _workerFuture = null;
      rethrow;
    }
  }

  Future<_Worker> _spawnWorker() async {
    _workerSpawnCount++;
    final fromWorker = ReceivePort();
    final onError = ReceivePort();
    final onExit = ReceivePort();
    final ready = Completer<SendPort>();

    fromWorker.listen((message) {
      final parts = message as List<Object?>;
      switch (parts[0]) {
        case WebworkScriptMessage.ready:
          if (!ready.isCompleted) ready.complete(parts[1]! as SendPort);
        case WebworkScriptMessage.command:
          final current = _current;
          // The run-id check is the whole reason the tag exists: a command
          // from a run the owner has already given up on must not be applied
          // to the document, which by then belongs to a different run or to
          // nobody.
          if (current == null || current.runId != parts[1]) return;
          try {
            // In the run's context, so the write joins the run's undo group
            // and not whatever else has a group open on this document.
            current.context.run(
              () => current.applier.apply(
                WebworkDomCommand.fromMap(parts[2]! as Map),
              ),
            );
          } catch (e) {
            // The owner rejected a write the replica accepted. That is a bug in
            // one of the two, not a script error — but it is still a failed run,
            // and the group must roll back what did land.
            _fail(
              current.runId,
              ScriptRunStatus.failed,
              WebworkScriptError(
                'The document rejected a script write: $e',
                kind: e.runtimeType.toString(),
              ),
              // The script is still running in the worker — we are giving up
              // on it, not being told it ended.
              abandonsWorker: true,
            );
          }
        case WebworkScriptMessage.audit:
          final current = _current;
          if (current == null || current.runId != parts[1]) return;
          current.transcript.audit.addAll([
            for (final raw in parts[2]! as List)
              AgentAuditEntry.fromMap(raw as Map),
          ]);
        case WebworkScriptMessage.output:
          final current = _current;
          // The same run-id rule the commands follow, and for the same reason:
          // a line from a run the owner gave up on belongs to nobody.
          if (current == null || current.runId != parts[1]) return;
          final line = WebworkScriptOutput.fromMap(parts[2]! as Map);
          current.transcript.lines.add(line);
          // Handed on **before** it is anything else's: §5.4 asks the panel to
          // update while the run is in flight, and a caller that only saw the
          // settled transcript could not.
          //
          // Outside the run's context, always. A worker is spawned inside the
          // first run that needs one, so this listener would otherwise carry
          // that run's context and the caller's callback would run in it —
          // and whatever the caller wrote there would join the run's undo
          // group. What a caller does with a line is the caller's.
          Zone.root.run(() => current.onOutput?.call(line));
        case WebworkScriptMessage.done:
          final current = _current;
          if (current == null || current.runId != parts[1]) return;
          if (!current.done.isCompleted) {
            current.done.complete(Map<String, Object?>.from(parts[2]! as Map));
          }
      }
    });
    onError.listen((message) {
      final parts = message as List<Object?>;
      _failCurrent(
        ScriptRunStatus.failed,
        WebworkScriptError('${parts.first}', kind: 'isolate'),
        abandonsWorker: true,
      );
      if (!ready.isCompleted) {
        ready.completeError(StateError('${parts.first}'));
      }
    });
    onExit.listen((_) {
      // Only reachable when the worker died without reporting — a crash, or an
      // `exit()` from a dcli-reachable path. Without this the run would hang
      // until its deadline and be reported as a timeout, which is the wrong
      // diagnosis.
      _failCurrent(
        ScriptRunStatus.failed,
        const WebworkScriptError(
          'The script isolate exited without reporting a result.',
          kind: 'isolate',
        ),
        abandonsWorker: true,
      );
      if (!ready.isCompleted) {
        ready.completeError(
          StateError('The script isolate exited before reporting ready.'),
        );
      }
    });

    final isolate = await Isolate.spawn(
      webworkScriptWorkerMain,
      [fromWorker.sendPort],
      onError: onError.sendPort,
      onExit: onExit.sendPort,
      debugName: 'webwork-script',
    );

    try {
      return _Worker(isolate, await ready.future, fromWorker, onError, onExit);
    } catch (_) {
      isolate.kill(priority: Isolate.immediate);
      fromWorker.close();
      onError.close();
      onExit.close();
      rethrow;
    }
  }

  /// Kills the resident worker, so the next run starts from a fresh one.
  Future<void> _discardWorker() async {
    final future = _workerFuture;
    _workerFuture = null;
    if (future == null) return;
    try {
      (await future).close();
    } catch (_) {
      // A worker that never came up has nothing to close, and the failure that
      // stopped it has already been reported through the run it was spawned
      // for.
    }
  }

  /// Fails [runId] if it is still the run in flight.
  void _fail(
    String runId,
    ScriptRunStatus status,
    WebworkScriptError error, {
    bool abandonsWorker = false,
  }) {
    final current = _current;
    if (current == null || current.runId != runId) return;
    if (!current.done.isCompleted) {
      current.done.completeError(
        _ScriptFailure(status, error, abandonsWorker: abandonsWorker),
      );
    }
  }

  void _failCurrent(
    ScriptRunStatus status,
    WebworkScriptError error, {
    bool abandonsWorker = false,
  }) {
    final current = _current;
    if (current != null) {
      _fail(current.runId, status, error, abandonsWorker: abandonsWorker);
    }
  }

  /// Releases the resident worker.
  ///
  /// On [WebworkD4rtScriptHost] rather than on [WebworkScriptHost]: the port
  /// describes what a caller asks of a host, and only this implementation holds
  /// an isolate. A composition root builds this class by name and can release
  /// it by name.
  ///
  /// Idempotent, and [isDisposed] records that it happened — which is the only
  /// way anybody can check that a root released what it built. An isolate leak
  /// is invisible to a test framework, so without the flag "the composition
  /// root owns its teardown" would be a claim resting on a reading of the
  /// source.
  Future<void> dispose() {
    _disposed = true;
    return _discardWorker();
  }

  /// Whether [dispose] has been called.
  @visibleForTesting
  bool get isDisposed => _disposed;
  bool _disposed = false;

  @override
  Future<WebworkScriptAnalysis> analyze(WebworkScriptSource source) async {
    final hash = source.sourceHash;
    final cached = _analyses[hash];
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
            frames: [
              WebworkScriptFrame(
                line: parsed.lineInfo.getLocation(diagnostic.offset).lineNumber,
                column: parsed.lineInfo
                    .getLocation(diagnostic.offset)
                    .columnNumber,
              ),
            ],
            kind: diagnostic.diagnosticCode.lowerCaseName,
          ),
    ]);
    _analyses[hash] = analysis;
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

  /// Whether this ending left the worker in a state nobody can describe.
  ///
  /// True when the run was abandoned **while the interpreter was still
  /// executing** — a timeout, a cancellation, a write the owner rejected — or
  /// when the isolate died. False for a script that failed on its own terms: a
  /// thrown exception or an exhausted mutation budget is reported through a
  /// clean `done`, so the worker is idle and correct, and discarding it would
  /// charge a respawn for a typo, which is the commonest ending there is while
  /// somebody is writing a script.
  final bool abandonsWorker;

  _ScriptFailure(this.status, this.error, {this.abandonsWorker = false});

  @override
  String toString() => '_ScriptFailure(${status.name}: ${error.message})';
}

/// The resident worker and the ports that reach it.
class _Worker {
  _Worker(
    this.isolate,
    this.requests,
    this._fromWorker,
    this._onError,
    this._onExit,
  );

  final Isolate isolate;

  /// The port the owner posts [WebworkScriptRequest]s on.
  final SendPort requests;

  final ReceivePort _fromWorker;
  final ReceivePort _onError;
  final ReceivePort _onExit;

  void close() {
    isolate.kill(priority: Isolate.immediate);
    _fromWorker.close();
    _onError.close();
    _onExit.close();
  }
}

/// The run the port listener is currently serving.
class _CurrentRun {
  _CurrentRun(
    this.runId,
    this.sink,
    this.applier,
    this.done,
    this.onOutput,
    this.transcript,
    this.context,
  );

  /// The zone the run's group body is running in.
  final Zone context;

  final String runId;
  final WebworkLocalDomSink sink;

  /// What a command from the worker is applied through: [sink], or — for an
  /// agent-initiated run — the D35 §4 proxy's sink over it.
  final WebworkDomSink applier;
  final Completer<Map<String, Object?>> done;

  /// The caller's live sink (D33 §5.4), or null when it wanted none.
  final void Function(WebworkScriptOutput line)? onOutput;

  /// Where the lines are kept. Bounded in the **worker**, which is the only end
  /// that can stop a runaway before it reaches the port.
  final _Transcript transcript;
}

/// A run's output while it is being collected (D33 §5.4).
class _Transcript {
  final List<WebworkScriptOutput> lines = [];

  /// The D35 §6 entries of the agent tool calls the script made.
  final List<AgentAuditEntry> audit = [];

  /// How many lines the worker produced and did not send.
  int dropped = 0;

  WebworkScriptTranscript settle() => WebworkScriptTranscript(
    lines: List.unmodifiable(lines),
    droppedLines: dropped,
  );
}
