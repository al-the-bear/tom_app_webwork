/// The D32 §6.2 worker isolate: what runs on the far side of the port.
///
/// ## Why a replica, and not marshalled calls
///
/// §6.2 describes the DOM as marshalled across the isolate boundary. Taken
/// literally that means a blocking call per DOM access — and it is not
/// implementable, for one hard reason: `D4rt.execute` is **synchronous**, and
/// Dart offers no synchronous cross-isolate call. A script's `document.root`
/// cannot await anything.
///
/// So the boundary is crossed once, in each direction, rather than per access:
///
/// * **Reads** are local. The worker rebuilds a [WebworkDocument] replica from
///   a primitives snapshot (a live document is unsendable — it owns a broadcast
///   `StreamController`) and the DOM reads it directly. A script therefore sees
///   its own writes, which is the property that matters and the one a
///   write-only channel would lose.
/// * **Writes** are values. Each becomes a [WebworkDomCommand], applied to the
///   replica first and then streamed to the owner, who applies it through the
///   D2 §2.3 mutation API. `SendPort` preserves order, so the owner replays the
///   writes in the order the script made them — which is exactly what D2 §8.2
///   promises about the change stream.
///
/// The consequence worth stating plainly: the owner's document trails the
/// worker's replica by the port's latency. Nothing reads the owner's document
/// during a run — the run *is* the editor's operation — and a run that fails
/// mid-stream rolls back whatever had landed, newest-first, which is what
/// D32 §3.1 requires of a partially-applied run either way.
///
/// ## Why the worker is resident
///
/// The isolate outlives a run and serves many (D32 §6.1). It was spawned per
/// run, which threw away everything d4rt had built the moment the run ended —
/// and the *spawn* is not what that cost. Measured on a 6.4 kB script: a bare
/// `Isolate.spawn` + round trip + kill is 0.2–0.6 ms, while a run against a
/// **fresh** interpreter is 7–8.6 ms against 3.5–5 ms for a resident one. Half
/// the run was d4rt re-furnishing an interpreter it had already furnished.
///
/// Residency costs two things, and both are answered here rather than hoped
/// for:
///
/// * **One interpreter per bridge set.** A registered corpus cannot be
///   unregistered, so the worker keeps one [D4rt] per *set* of them — the dcli
///   corpus and the D35 agents corpus, so four at most — built on first use. An
///   `agent`-profile run reaches an interpreter into which neither was ever
///   registered, so the §4.3.1 gate stays a fact about a program.
/// * **The DOM must be per run.** The registration is done once, so it is given
///   a *supplier*; the slot it reads is repointed at each run's replica. A
///   captured `WebworkDom` would have made every run after the first read the
///   first run's document.
///
/// What residency cannot survive is a **timeout**: `D4rt.execute` is
/// synchronous, so a worker running away cannot service a stop message, and the
/// only way to end it is to kill the isolate. The owner therefore kills and
/// discards the worker on a timeout, a cancellation, or any death — the next
/// run spawns a fresh one. That is the restart cost, paid only in the cases
/// where something already went wrong, and it is what makes "no poisoned
/// interpreter survives into the next run" structural rather than a claim.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:meta/meta.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_d4rt/d4rt.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'script_bridges.dart';
import 'transcript_stdout.dart';

/// Message tags on the worker → owner port. Strings rather than an enum because
/// the value crosses an isolate boundary and an enum would have to be encoded
/// anyway; naming them here keeps the two ends from drifting.
abstract final class WebworkScriptMessage {
  /// The worker is up. Payload: its own `SendPort`, on which the owner posts
  /// requests. Sent exactly once, before any run.
  static const ready = 'ready';

  /// One DOM write, as `WebworkDomCommand.toMap()`.
  static const command = 'command';

  /// One line the script wrote, as `WebworkScriptOutput.toMap()` (D33 §5.4).
  ///
  /// Sent as it happens rather than gathered into `done`, because §5.4 asks the
  /// panel to stream *while the run is in flight* — a transcript that arrived
  /// with the verdict would be a transcript nobody could use to watch a run
  /// that has not ended.
  static const output = 'output';

  /// One batch of D35 §6 audit entries, from an agent tool call the script
  /// made (`AgentAuditEntry.toMap()` each). Sent as the call ends rather than
  /// gathered into `done`, so a run the owner abandons still reports the calls
  /// it had completed.
  static const audit = 'audit';

  /// The run finished. Payload: `{status, value, error, droppedLines,
  /// parsed}` — `parsed` says whether this run parsed its source or took it
  /// from the §6.1 cache, and `error` carries `frames` when the interpreter
  /// reported any (D33 §5.4).
  static const done = 'done';
}

/// Everything the worker needs, as sendable primitives.
///
/// A class rather than a bare map so the two ends share one spelling of every
/// key; it encodes to a map at the port because that is what a port carries.
class WebworkScriptRequest {
  /// The run this request belongs to.
  ///
  /// Carried so that **every** message the worker sends back is tagged with it.
  /// A per-run isolate had no need for one — it was killed before the next run
  /// existed — but a resident worker's port is shared across runs, and a
  /// `command` that arrives after its run has been abandoned must not be
  /// applied to whatever is running now.
  ///
  /// **It has no local discriminator today, and that is recorded rather than
  /// hidden.** Removing the check leaves the suite green, because two other
  /// properties already make a late message impossible: a port preserves order,
  /// so everything a *completed* run sent arrives before its `done`; and an
  /// *abandoned* run's worker is killed, so it sends nothing more. The tag is
  /// the third guard and the only one that does not rest on a policy — and the
  /// likeliest future change is to that policy, since "keep the worker after a
  /// recoverable failure" is exactly the narrowing this host already makes once.
  final String runId;

  final Map<String, Object?> snapshot;
  final String source;

  /// `ScriptSource.sourceHash` of [source] — the D32 §6.1 AST-cache key.
  ///
  /// Computed once, by the host, which already holds it for the run record:
  /// the worker keys its cache on the same value the record names, so "which
  /// program" means one thing on both sides of the port.
  final String sourceHash;

  /// How many parsed programs the worker's §6.1 cache may hold, from the D3
  /// §1.2 `scripting` settings group. Carried per run because the group can
  /// change between runs; the worker evicts down to it before it serves.
  final int astCacheCapacity;

  final String entryPoint;
  final List<Object?> arguments;
  final bool dcliBridges;

  /// Whether the D35 agents corpus is registered for this run (D32 §4.3.1).
  ///
  /// Carried beside [dcliBridges] because it is the same kind of fact — which
  /// libraries the interpreter this run uses has been furnished with — and not
  /// beside the rest of the resolved set, which is enforced elsewhere.
  final bool agentsApi;

  /// How the run's document names itself to the agents corpus. Null when the
  /// caller had no locator to give.
  final String? documentLocator;

  /// Whether the script's own `document` is the D35 §4 scope-bound proxy —
  /// true for an **agent-initiated** run (`ScriptProfile.agent`). A
  /// user-initiated run's handle is D32's decision and stays whole (§4.7).
  /// The agents corpus is scoped either way: every agent tool call is.
  final bool scopedDocument;

  final int budget;

  /// The invoking section — the script's `section` global (D32 §4.2).
  final String? sectionId;

  /// The sheet a sheet-scoped run is bound to — the script's `currentSheet`.
  final String? currentSheetId;

  /// The other open documents, as the owner listed them (`dom.documents`).
  final List<String> openDocuments;

  /// The resolved D32 §4.3.1 `allowSave`.
  final bool allowSave;

  /// Whether the owner bound a save to the run. Without one, `save()` refuses
  /// at the script's own call rather than after the run.
  final bool saveBound;

  /// The run's profile and its resolved deadline — carried so the script's
  /// `ScriptContext` states the run it belongs to. The deadline is enforced
  /// by the owner, which is the only side that can stop a synchronous run.
  final ScriptProfile profile;
  final int timeoutMs;

  const WebworkScriptRequest({
    required this.runId,
    required this.snapshot,
    required this.source,
    required this.sourceHash,
    required this.entryPoint,
    required this.arguments,
    required this.dcliBridges,
    required this.agentsApi,
    required this.budget,
    this.astCacheCapacity = ScriptingPermissionSet.defaultAstCacheCapacity,
    this.documentLocator,
    this.scopedDocument = false,
    this.sectionId,
    this.currentSheetId,
    this.openDocuments = const [],
    this.allowSave = false,
    this.saveBound = false,
    this.profile = ScriptProfile.full,
    this.timeoutMs = 0,
  });

  /// The interpreter this request must run on.
  ///
  /// A registered bridge corpus cannot be withdrawn, so an interpreter is
  /// identified by **every** corpus it has been furnished with — not just the
  /// dcli one. Keying on a single flag would have let a run that withheld
  /// `agentsApi` resolve `package:webwork/agents.dart` because an earlier run
  /// with the same `dcliBridges` value had it registered, which is precisely
  /// the guard D32 §4.3.1 says must be a fact about a program.
  (bool, bool) get bridgeSet => (dcliBridges, agentsApi);

  Map<String, Object?> toMap() => {
    'runId': runId,
    'snapshot': snapshot,
    'source': source,
    'sourceHash': sourceHash,
    'astCacheCapacity': astCacheCapacity,
    'entryPoint': entryPoint,
    'arguments': arguments,
    'dcliBridges': dcliBridges,
    'agentsApi': agentsApi,
    'documentLocator': documentLocator,
    'budget': budget,
    'scopedDocument': scopedDocument,
    'sectionId': sectionId,
    'currentSheetId': currentSheetId,
    'openDocuments': openDocuments,
    'allowSave': allowSave,
    'saveBound': saveBound,
    'profile': profile.name,
    'timeoutMs': timeoutMs,
  };

  static WebworkScriptRequest fromMap(Map<Object?, Object?> map) =>
      WebworkScriptRequest(
        runId: map['runId']! as String,
        snapshot: Map<String, Object?>.from(map['snapshot']! as Map),
        source: map['source']! as String,
        sourceHash: map['sourceHash']! as String,
        astCacheCapacity: map['astCacheCapacity']! as int,
        entryPoint: map['entryPoint']! as String,
        arguments: List<Object?>.from(map['arguments']! as List),
        dcliBridges: map['dcliBridges']! as bool,
        agentsApi: map['agentsApi']! as bool,
        documentLocator: map['documentLocator'] as String?,
        budget: map['budget']! as int,
        scopedDocument: map['scopedDocument']! as bool,
        sectionId: map['sectionId'] as String?,
        currentSheetId: map['currentSheetId'] as String?,
        openDocuments: List<String>.from(map['openDocuments']! as List),
        allowSave: map['allowSave']! as bool,
        saveBound: map['saveBound']! as bool,
        profile: ScriptProfile.values.byName(map['profile']! as String),
        timeoutMs: map['timeoutMs']! as int,
      );
}

/// The resident isolate's entry point.
///
/// Top-level and public because `Isolate.spawn` requires a top-level or static
/// function. It announces itself with a [WebworkScriptMessage.ready] carrying
/// the port the owner posts requests on, then serves them one at a time until
/// the isolate is killed — which is the only way it ends, since a synchronous
/// interpreter cannot be asked to stop.
void webworkScriptWorkerMain(List<Object?> payload) {
  final toOwner = payload[0]! as SendPort;
  final requests = ReceivePort();
  final worker = WebworkResidentScriptWorker(
    (message) => toOwner.send(message),
  );
  toOwner.send([WebworkScriptMessage.ready, requests.sendPort]);
  requests.listen((message) {
    worker.serve(WebworkScriptRequest.fromMap(message as Map));
  });
}

/// The worker body, with the port abstracted to a plain callback and the
/// interpreters held across runs.
///
/// A class rather than a function because residency *is* state: one [D4rt] per
/// bridge set and one slot holding the current run's DOM. Separated from
/// [webworkScriptWorkerMain] so a test can drive it without an isolate — the
/// interesting behaviour (bridge gating, replica-then-forward ordering, error
/// shape, and now cross-run isolation) is all here and none of it is about
/// isolates.
class WebworkResidentScriptWorker {
  WebworkResidentScriptWorker(this._send);

  final void Function(List<Object?> message) _send;

  /// One interpreter per **bridge set**, furnished on first use.
  ///
  /// Four entries at most, and keyed by the set rather than pooled, because a
  /// registered bridge corpus cannot be withdrawn: an interpreter that has seen
  /// `package:dcli/dcli.dart` would resolve it for every later script,
  /// including one whose resolved permissions withheld it. A few instances is
  /// the cheap way to keep §4.3.1 a fact about a program — and the key is the
  /// whole set rather than one flag, because two gated corpora make four
  /// interpreters and not two.
  final Map<(bool, bool), D4rt> _interpreters = {};

  /// What the registered getters read. Repointed per run.
  WebworkScriptRunScope? _current;

  /// The D32 §6.1 parsed-AST cache: programs keyed by `sourceHash`, least
  /// recently used first.
  ///
  /// A [D4rtProgram] carries only syntax and holds no interpreter state, so one
  /// entry serves every bridge set's interpreter, and two runs of it share
  /// nothing — `executeProgram` rebuilds declarations and environment. Lives
  /// as long as the worker: a host that discards the worker (timeout,
  /// cancellation, death, `dispose`) discards the cache with it, which is the
  /// "never persisted" half of §6.1 by construction.
  final Map<String, D4rtProgram> _programs = {};

  /// How many times this worker has called `D4rt.parse`.
  ///
  /// The observable form of §6.1's "MUST NOT re-parse": a test that runs one
  /// source twice reads 1 here. Counts attempts, so a source that fails to
  /// parse — and is therefore not cached — counts every time.
  @visibleForTesting
  int get parseCount => _parseCount;
  int _parseCount = 0;

  /// How many programs the cache holds now.
  @visibleForTesting
  int get cachedProgramCount => _programs.length;

  /// The cached program for [request], parsing and caching it on a miss.
  ///
  /// Returns whether this call parsed, so the `done` message can say so.
  (D4rtProgram, bool) _program(D4rt interpreter, WebworkScriptRequest request) {
    final capacity = request.astCacheCapacity < 1
        ? 1
        : request.astCacheCapacity;
    final hit = _programs.remove(request.sourceHash);
    if (hit != null) {
      // Re-inserted at the end: a `LinkedHashMap` iterates in insertion order,
      // so the first key is always the least recently used.
      _programs[request.sourceHash] = hit;
      _evictTo(capacity);
      return (hit, false);
    }
    _parseCount++;
    // A parse failure throws here, before anything is cached: a source that
    // does not parse has no program to keep.
    final program = interpreter.parse(request.source);
    _programs[request.sourceHash] = program;
    _evictTo(capacity);
    return (program, true);
  }

  void _evictTo(int capacity) {
    while (_programs.length > capacity) {
      _programs.remove(_programs.keys.first);
    }
  }

  /// Runs one request and reports its outcome. Never throws: a script's failure
  /// is a value (§3.3 rule 4), and a host failure here would kill the worker
  /// and take the residency with it.
  void serve(WebworkScriptRequest request) {
    Object? value;
    Map<String, Object?>? error;
    var status = ScriptRunStatus.ok;
    // Counted rather than inferred: the owner cannot tell "the script stopped
    // printing" from "the worker stopped sending", and §5.4 requires the
    // truncation to be stated rather than silent.
    var dropped = 0;
    var parsed = false;
    D4rt? interpreter;

    try {
      final replica = webworkDecodeDocumentSnapshot(request.snapshot);
      final sink = WebworkReplicaDomSink(
        replica,
        (command) => _send([
          WebworkScriptMessage.command,
          request.runId,
          command.toMap(),
        ]),
        budget: request.budget,
        // D3 §2.2: a child slot into another storage backend is refused here,
        // at the script's own call, as well as again by the owner.
        documentLocator: request.documentLocator,
      );
      // D32 §2.1 / §2.2: what the owner lends this run. It lists the other
      // open documents and lends none of them — the owner is across the
      // port and every DOM call is synchronous — and its save is a command
      // the owner performs once the run has kept its writes.
      final context = WebworkDomContext(
        locator: request.documentLocator,
        openDocuments: request.openDocuments,
        allowSave: request.allowSave,
        save: request.saveBound
            ? (_) {
                sink.apply(
                  const WebworkDomCommand(
                    WebworkDomCommandKind.save,
                    <String, Object?>{},
                  ),
                );
                return Future<WebworkSaveResult?>.value();
              }
            : null,
      );
      // D35 §4: the proxy is the only handle an agent tool call receives, so
      // the agents corpus gets it whatever the profile; the script's own
      // `document` gets it when an agent started the run. The tool calls'
      // proxy is lent no save: an agent proposes, the user commits.
      final scoped = WebworkScopedDom(
        replica,
        sink,
        context: WebworkDomContext(
          locator: request.documentLocator,
          openDocuments: request.openDocuments,
        ),
      );
      final dom = request.scopedDocument
          ? WebworkScopedDom(replica, sink, context: context)
          : WebworkDom(replica, sink, context: context);
      // D32 §4.2 — the invoking section and the sheet a sheet-scoped run is
      // bound to, resolved through the run's own DOM so a scope applies.
      final sectionId = request.sectionId;
      final sheetId = request.currentSheetId;
      WebworkSheetContentView? currentSheet;
      if (sheetId != null) {
        final view = dom.currentDocument.require(sheetId).view;
        if (view is! WebworkSheetContentView) {
          throw WebworkDomException(
            'currentSheet names section $sheetId, which is not a spreadsheet.',
          );
        }
        currentSheet = view;
      }
      final scriptContext = WebworkScriptContext(
        dom: dom,
        profile: request.profile,
        permissions: ScriptPermissions(
          dcliBridges: request.dcliBridges,
          agentsApi: request.agentsApi,
          allowSave: request.allowSave,
          timeout: Duration(milliseconds: request.timeoutMs),
        ),
        section: sectionId == null
            ? null
            : dom.currentDocument.section(sectionId),
        currentSheet: currentSheet,
        args: request.arguments,
      );
      // D33 §5.4's ceiling, enforced **here** rather than on the owner. The
      // case it exists for is a runaway loop that prints, and a worker that
      // sent every line would flood the port long before the owner could
      // decide to drop any of them.
      var sent = 0;
      void emit(WebworkScriptStream stream, String text) {
        if (sent >= WebworkScriptTranscript.maxLines) {
          dropped++;
          return;
        }
        sent++;
        _send([
          WebworkScriptMessage.output,
          request.runId,
          WebworkScriptOutput(
            stream: stream,
            text: WebworkScriptTranscript.clip(text),
          ).toMap(),
        ]);
      }

      // Every tool call the script makes is recorded (D35 §6.3); the owner
      // holds the log, so each batch goes back as it is made.
      final audit = AgentMemoryAuditLog();
      audit.appended.listen(
        (batch) => _send([
          WebworkScriptMessage.audit,
          request.runId,
          [for (final entry in batch) entry.toMap()],
        ]),
      );
      _current = WebworkScriptRunScope(
        output: emit,
        context: scriptContext,
        agents: WebworkAgentToolContext(
          audit: audit,
          documents: [
            WebworkAgentDocument(
              locator: request.documentLocator ?? webworkCurrentDocumentLocator,
              dom: scoped,
              document: replica,
              // Its writes are forwarded as they are made; the run's one
              // group on the owner is what rolls them back (D35 §3.1, §3.5).
              replica: true,
            ),
          ],
          // D35 §5: consent is per invocation and default-false, and a script
          // is never an invocation that carries it. This is the second half of
          // the §2 recursion guard — the first is that `webwork_run_script` is
          // not in the script presentation at all — and it is what refuses
          // `webwork_create_script_section` with `run: true`.
          invocation: webworkAgentInvocation(),
        ),
      );

      final furnished = _interpreters.putIfAbsent(request.bridgeSet, () {
        final fresh = D4rt();
        webworkGrantScriptPermissions(fresh);
        registerWebworkScriptBridges(
          fresh,
          // The supplier, not the scope: this interpreter serves every later
          // run too, and each has its own replica.
          () => _current!,
          // Only the two flags the worker can act on — the corpora it
          // registers. The rest of the resolved set is enforced where it
          // applies: `timeout` by the owner's deadline (a process cannot
          // reliably stop itself) and `allowSave` at the save call. Passing the
          // whole record here would suggest this function honours things it
          // does not.
          ScriptPermissions(
            dcliBridges: request.dcliBridges,
            agentsApi: request.agentsApi,
            allowSave: false,
            timeout: Duration.zero,
          ),
        );
        return fresh;
      });
      interpreter = furnished;

      final (program, didParse) = _program(furnished, request);
      parsed = didParse;

      // `print` is captured by the **zone**, which is what d4rt's own `print`
      // routes through — its `NativeFunction` calls Dart's `print`, and that
      // goes to `Zone.current.print`. Measured before it was relied on.
      //
      // Only the run is wrapped, so the worker's own diagnostics are not
      // swallowed into somebody's transcript.
      //
      // `dart:io`'s `stdout` and `stderr` are redirected to the same transcript
      // through `IOOverrides`, which is what those getters consult: the host
      // grants `dart:io`, and a line written there would otherwise go to a
      // console nobody using the app can see.
      value = _sendableValue(
        IOOverrides.runZoned(
          () => runZoned(
            () => furnished.executeProgram(
              program,
              name: request.entryPoint,
              positionalArgs: request.arguments,
            ),
            zoneSpecification: ZoneSpecification(
              print: (self, parent, zone, line) =>
                  emit(WebworkScriptStream.stdout, line),
            ),
          ),
          stdout: () =>
              WebworkTranscriptStdout(WebworkScriptStream.stdout, emit),
          stderr: () =>
              WebworkTranscriptStdout(WebworkScriptStream.stderr, emit),
        ),
      );
    } on WebworkDomBudgetException catch (e) {
      // The direct path: the sink raised it into Dart code. Reachable when the
      // sink is driven from outside an interpreted frame; a script's own writes
      // take the wrapped path below.
      status = ScriptRunStatus.failed;
      error = {'message': e.toString(), 'kind': 'budget'};
    } on SourceCodeD4rtException catch (e) {
      // Named rather than inferred, because the **host** answers this one: it
      // owns a parser, and d4rt states its positions only as prose inside the
      // message. The kind is the whole of what crosses the port.
      status = ScriptRunStatus.failed;
      error = {'message': e.toString(), 'kind': 'parse'};
    } catch (e, stack) {
      status = ScriptRunStatus.failed;
      error = {
        ...(_budgetError(e) ?? _errorMap(e, stack)),
        'frames': ?_frames(interpreter),
      };
    } finally {
      // Dropped as soon as the run ends, so a resident interpreter does not
      // pin the previous run's replica — and so a stray access between runs
      // fails loudly instead of reading a document nobody is editing.
      _current = null;
      // And the same for what the *interpreter* retains. A resident `D4rt`
      // pins its last run's parsed unit, visitor and script-declared
      // environment for the life of the instance — which is precisely the
      // retention d4rt's own `dispose` exists to release, and precisely what
      // residency would otherwise have introduced. It keeps the process-global
      // pool, the warm parent and the bound module environments, so it costs
      // nothing residency is for: measured over eight runs, an arm that
      // disposes is not slower than one that does not.
      //
      // It does not touch the §6.1 cache. `dispose` releases the module
      // loader's parsed units — the ones `executeProgram` loaded for imports —
      // while a cached [D4rtProgram] holds its own unit outside the loader, so
      // the cache and an unconditional dispose are both right.
      _interpreters[request.bridgeSet]?.dispose();
    }

    _send([
      WebworkScriptMessage.done,
      request.runId,
      {
        'status': status.name,
        'value': value,
        'error': ?error,
        'droppedLines': dropped,
        'parsed': parsed,
      },
    ]);
  }
}

/// Turns whatever a script returned into something a port can carry.
///
/// A script may return an interpreted instance, a bridged handle, or a closure —
/// none of which are sendable, and none of which mean anything on the far side
/// even if they were. Primitives and collections of primitives pass through;
/// everything else is reduced to its `toString()`, which is what a caller can
/// actually use.
Object? _sendableValue(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  if (value is List) return [for (final entry in value) _sendableValue(entry)];
  if (value is Map) {
    return {
      for (final entry in value.entries)
        entry.key.toString(): _sendableValue(entry.value),
    };
  }
  return value.toString();
}

/// The §6.4 error shape: a message and a kind.
///
/// Positions are **not** read from the message. A script `throw` reaches the
/// host as the thrown value itself, carrying the *interpreter's* Dart trace;
/// the script's own frames come from `D4rt.lastErrorTrace` ([_frames]). This
/// used to scrape `line N` out of the message with a regular expression, which
/// would equally have found one a user had written into their own error text.
Map<String, Object?> _errorMap(Object error, StackTrace stack) => {
  'message': error.toString(),
  'kind': error.runtimeType.toString(),
};

/// The D33 §5.4 frames of the error that just left [interpreter], innermost
/// first, as port-ready maps — or null when it reported none.
///
/// Only frames in the **main program** (`source == null`: `tom_d4rt` leaves
/// its main source unnamed) are positions in the script the user wrote; a frame
/// in an imported library would be a line in somebody else's file, and the
/// panel would jump to the wrong text. The splice line map, which turns a line
/// of the compiled source into a line of the section it was written in, is the
/// UI controller's: it is the side that spliced.
List<Map<String, Object?>>? _frames(D4rt? interpreter) {
  if (interpreter == null) return null;
  final frames = [
    for (final frame in interpreter.lastErrorTrace)
      if (frame.source == null)
        WebworkScriptFrame(
          line: frame.line,
          column: frame.column,
          member: frame.member,
        ).toMap(),
  ];
  return frames.isEmpty ? null : frames;
}

/// The §6.2 budget failure, recovered from d4rt's wrapper — or null.
///
/// The `on WebworkDomBudgetException` branch above never sees a *script's*
/// overrun: the throw happens inside an interpreted frame, and d4rt reports it
/// as `RuntimeD4rtException: Runtime Error: Unexpected error: <the original's
/// toString()>`. That left the budget — the one §6.2 mechanism a user can
/// actually act on — arriving as an opaque interpreter error, which tells
/// somebody whose loop writes too much nothing about their loop.
///
/// The discriminator is the exception **type's own name**, embedded verbatim in
/// the wrapper, rather than a phrase from its sentence or a guess from the
/// mutation count — a script may legitimately make exactly `budget` writes and
/// then fail for an unrelated reason, and a count would call that a budget
/// failure.
Map<String, Object?>? _budgetError(Object error) {
  const marker = 'WebworkDomBudgetException';
  final message = error.toString();
  final at = message.indexOf(marker);
  if (at < 0) return null;
  // The original's own sentence, without d4rt's wrapper prefix: the actionable
  // half is "the run exceeded its budget of N document mutations".
  return {'message': message.substring(at), 'kind': 'budget'};
}
