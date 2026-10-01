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
  /// made (`WebworkAuditEntry.toMap()` each). Sent as the call ends rather than
  /// gathered into `done`, so a run the owner abandons still reports the calls
  /// it had completed.
  static const audit = 'audit';

  /// The run finished. Payload: `{status, value, error, droppedLines}`.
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

  const WebworkScriptRequest({
    required this.runId,
    required this.snapshot,
    required this.source,
    required this.entryPoint,
    required this.arguments,
    required this.dcliBridges,
    required this.agentsApi,
    required this.budget,
    this.documentLocator,
    this.scopedDocument = false,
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
        'entryPoint': entryPoint,
        'arguments': arguments,
        'dcliBridges': dcliBridges,
        'agentsApi': agentsApi,
        'documentLocator': documentLocator,
        'budget': budget,
        'scopedDocument': scopedDocument,
      };

  static WebworkScriptRequest fromMap(Map<Object?, Object?> map) =>
      WebworkScriptRequest(
        runId: map['runId']! as String,
        snapshot: Map<String, Object?>.from(map['snapshot']! as Map),
        source: map['source']! as String,
        entryPoint: map['entryPoint']! as String,
        arguments: List<Object?>.from(map['arguments']! as List),
        dcliBridges: map['dcliBridges']! as bool,
        agentsApi: map['agentsApi']! as bool,
        documentLocator: map['documentLocator'] as String?,
        budget: map['budget']! as int,
        scopedDocument: map['scopedDocument']! as bool,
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
      );
      // D35 §4: the proxy is the only handle an agent tool call receives, so
      // the agents corpus gets it whatever the profile; the script's own
      // `document` gets it when an agent started the run.
      final scoped = WebworkScopedDom(replica, sink);
      final dom = request.scopedDocument ? scoped : WebworkDom(replica, sink);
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
      final audit = WebworkMemoryAuditLog();
      audit.appended.listen((batch) => _send([
            WebworkScriptMessage.audit,
            request.runId,
            [for (final entry in batch) entry.toMap()],
          ]));
      _current = WebworkScriptRunScope(
        output: emit,
        dom: dom,
        agents: WebworkAgentToolContext(
          audit: audit,
          documents: [
            WebworkAgentDocument(
              locator: request.documentLocator ??
                  webworkCurrentDocumentLocator,
              dom: scoped,
              document: replica,
            ),
          ],
          // D35 §5: consent is per invocation and default-false, and a script
          // is never an invocation that carries it. This is the second half of
          // the §2 recursion guard — the first is that `webwork_run_script` is
          // not in the script presentation at all — and it is what refuses
          // `webwork_create_script_section` with `run: true`.
          invocation: WebworkAgentInvocation.mint(),
        ),
      );

      final interpreter = _interpreters.putIfAbsent(request.bridgeSet, () {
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

      // `print` is captured by the **zone**, which is what d4rt's own `print`
      // routes through — its `NativeFunction` calls Dart's `print`, and that
      // goes to `Zone.current.print`. Measured before it was relied on.
      //
      // Only `execute` is wrapped, so the worker's own diagnostics are not
      // swallowed into somebody's transcript.
      //
      // `dart:io`'s `stdout` and `stderr` are redirected to the same transcript
      // through `IOOverrides`, which is what those getters consult: the host
      // grants `dart:io`, and a line written there would otherwise go to a
      // console nobody using the app can see.
      value = _sendableValue(IOOverrides.runZoned(
        () => runZoned(
          () => interpreter.execute(
            source: request.source,
            name: request.entryPoint,
            positionalArgs: request.arguments,
          ),
          zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) =>
                emit(WebworkScriptStream.stdout, line),
          ),
        ),
        stdout: () => WebworkTranscriptStdout(WebworkScriptStream.stdout, emit),
        stderr: () => WebworkTranscriptStdout(WebworkScriptStream.stderr, emit),
      ));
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
      error = _budgetError(e) ?? _errorMap(e, stack);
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
      // **This is the line to revisit when the interpreter gains a parse/
      // execute split.** `dispose` releases the module loader's parsed units,
      // which is where a cached `CompilationUnit` would live, so an AST cache
      // and an unconditional dispose cannot both be right.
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

/// The §6.4 error shape: a message and a kind, and **no position**.
///
/// There is none to give. `tom_d4rt` tracks no interpreted call stack and
/// attaches no offset to a runtime error — a script `throw` reaches the host as
/// the thrown value itself, carrying the *interpreter's* Dart trace. This used
/// to scrape `line N` out of the message with a regular expression, which found
/// the right number for a parse diagnostic and would equally have found one a
/// user had written into their own error text, pointing the panel at a line
/// that had nothing to do with the failure. Positions now come from the one
/// producer that knows any: the host's parser.
Map<String, Object?> _errorMap(Object error, StackTrace stack) => {
      'message': error.toString(),
      'kind': error.runtimeType.toString(),
    };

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
