import 'package:meta/meta.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/error/error.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_d4rt_host/tom_d4rt_host.dart';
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
///    streaming its writes back as commands on the run's channel (see
///    `script_worker.dart` for why it must). The worker, its residency and the
///    serialized run queue are `tom_d4rt_host`'s `D4rtHost`.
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
  /// that runs a program is (`tom_d4rt_host`'s `D4rtProgramCache`); this host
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

  /// The resident worker and its §6.1 parsed-program cache (`tom_d4rt_host`),
  /// over Webwork's delegate.
  final D4rtHost _host = D4rtHost(
    webworkScriptWorkerDelegate,
    debugName: 'webwork-script',
  );

  /// How many worker isolates this host has spawned.
  ///
  /// The one externally visible fact about residency, and the only way to state
  /// it as a property rather than as a timing: a host that serves ten runs from
  /// one worker reports 1, and one that discards its worker after a timeout
  /// reports 2.
  @visibleForTesting
  int get workerSpawnCount => _host.workerSpawnCount;

  /// How many runs this host has served whose worker had to **parse** the
  /// source rather than take it from the D32 §6.1 AST cache. Three runs of one
  /// unmodified source report 1.
  @visibleForTesting
  int get programParseCount => _host.programParseCount;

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
    // D35 §4.4: an agent-initiated run's writes are checked again on the real
    // document before they apply, not trusted because the worker's proxy
    // accepted them.
    final WebworkDomSink applier = run.profile == ScriptProfile.agent
        ? WebworkScopedDomSink(run.document, sink)
        : sink;
    final deadline = _timeBudget(run, permissions);
    // Called inside the group's body, so `D4rtHost` hands every channel
    // message to [applier] in this zone and each write joins the run's undo
    // group rather than whatever else has a group open on this document.
    final outcome = await _host.run(
      D4rtRunRequest(
        runId: runId,
        source: run.source.source,
        sourceHash: run.source.sourceHash,
        entryPoint: run.source.entryPoint,
        arguments: run.arguments,
        // D3 §1.2: the machine's settings group sizes the §6.1 cache.
        programCacheCapacity: run.settings.effectiveAstCacheCapacity,
        payload: WebworkScriptPayload(
          // Encoded through `WebworkSectionCodec`, which withholds a password
          // section's body (format §7.6) — so no password content crosses into
          // the interpreter's isolate at all. §5's exclusion holds here by the
          // shape of the snapshot, not by a check the worker could skip.
          snapshot: webworkEncodeDocumentSnapshot(run.document),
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
          timeoutMs: deadline.inMilliseconds,
        ).toMap(),
      ),
      deadline: deadline,
      cancellation: run.cancellation,
      onMessage: (tag, data) {
        switch (tag) {
          case WebworkScriptChannel.command:
            applier.apply(WebworkDomCommand.fromMap(data! as Map));
          case WebworkScriptChannel.audit:
            transcript.audit.addAll([
              for (final raw in data! as List)
                AgentAuditEntry.fromMap(raw as Map),
            ]);
        }
      },
      onOutput: run.onOutput,
    );
    transcript.output = outcome.transcript;
    if (outcome.isOk) return outcome.value;
    throw _ScriptFailure(
      _statusOf(outcome.status),
      await _errorOf(outcome.error!, run, deadline),
    );
  }

  static ScriptRunStatus _statusOf(D4rtRunStatus status) => switch (status) {
    D4rtRunStatus.ok => ScriptRunStatus.ok,
    D4rtRunStatus.failed => ScriptRunStatus.failed,
    D4rtRunStatus.timedOut => ScriptRunStatus.timedOut,
    D4rtRunStatus.cancelled => ScriptRunStatus.cancelled,
  };

  /// The D33 §5.4 error for [error], in Webwork's words where the host's
  /// would not name what the user ran.
  Future<WebworkScriptError> _errorOf(
    D4rtRunError error,
    WebworkScriptRun run,
    Duration deadline,
  ) async => switch (error.kind) {
    D4rtRunError.timeoutKind => WebworkScriptError(
      'The script exceeded its ${deadline.inMilliseconds}ms deadline.',
      kind: 'timeout',
    ),
    // The owner rejected a write the replica accepted. That is a bug in one of
    // the two, not a script error — but it is still a failed run, and the
    // group rolls back what did land.
    D4rtRunError.rejectedKind => WebworkScriptError(
      'The document rejected a script write: ${error.cause}',
      kind: error.cause.runtimeType.toString(),
    ),
    // D33 §5.4's positions, from whichever producer knows them. A source that
    // would not parse is answered by the parser that lives here — exact
    // offsets through `lineInfo`, where the worker could only have handed over
    // the line numbers d4rt writes into its prose. A runtime failure is
    // answered by the interpreter's own `lastErrorTrace`.
    D4rtRunError.parseKind => WebworkScriptError(
      error.message,
      frames: await _parseFrames(run.source),
      kind: error.kind,
    ),
    _ => WebworkScriptError(
      error.message,
      frames: [
        for (final frame in error.frames)
          WebworkScriptFrame(
            line: frame.line,
            column: frame.column,
            member: frame.member,
          ),
      ],
      kind: error.kind,
    ),
  };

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
    return _host.dispose();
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

  _ScriptFailure(this.status, this.error);

  @override
  String toString() => '_ScriptFailure(${status.name}: ${error.message})';
}

/// A run's output and audit while it is being collected (D33 §5.4, D35 §6).
class _Transcript {
  /// The D35 §6 entries of the agent tool calls the script made.
  final List<AgentAuditEntry> audit = [];

  /// What the run printed, bounded in the worker.
  TomOutputTranscript output = TomOutputTranscript.empty;

  TomOutputTranscript settle() => output;
}
