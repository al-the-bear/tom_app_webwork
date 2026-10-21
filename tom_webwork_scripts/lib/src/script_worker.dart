/// Webwork's part of the D32 §6.2 worker isolate: the replica, the DOM and the
/// command channel. The worker itself — residency, one interpreter per bridge
/// set, the §6.1 parsed-program cache, output capture and the error report —
/// is `tom_d4rt_host`'s.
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
/// * **Reads** are local. The delegate rebuilds a [WebworkDocument] replica
///   from a primitives snapshot (a live document is unsendable — it owns a
///   broadcast `StreamController`) and the DOM reads it directly. A script
///   therefore sees its own writes, which is the property that matters and the
///   one a write-only channel would lose.
/// * **Writes** are values. Each becomes a [WebworkDomCommand], applied to the
///   replica first and then sent on the run's channel
///   ([WebworkScriptChannel.command]) to the owner, who applies it through the
///   D2 §2.3 mutation API. A port preserves order, so the owner replays the
///   writes in the order the script made them — which is exactly what D2 §8.2
///   promises about the change stream.
///
/// The owner's document trails the worker's replica by the port's latency.
/// Nothing reads the owner's document during a run — the run *is* the
/// editor's operation — and a run that fails mid-stream rolls back whatever had
/// landed, newest-first, which is what D32 §3.1 requires of a partially-applied
/// run either way.
///
/// The bridges are registered once per resident interpreter, so they read a
/// *supplier* of the current run's scope, which [WebworkScriptWorkerDelegate]
/// fills in `begin` and empties in `end`: a captured `WebworkDom` would have
/// made every run after the first read the first run's document.
library;

import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_d4rt/d4rt.dart';
import 'package:tom_d4rt_host/tom_d4rt_host.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import 'script_bridges.dart';

/// The tags Webwork sends on a run's channel. Strings because they cross an
/// isolate boundary; named here so the two ends cannot drift.
abstract final class WebworkScriptChannel {
  /// One DOM write, as `WebworkDomCommand.toMap()`.
  static const command = 'command';

  /// One batch of D35 §6 audit entries from an agent tool call the script
  /// made (`AgentAuditEntry.toMap()` each). Sent as the call ends, so a run the
  /// owner abandons still reports the calls it had completed.
  static const audit = 'audit';
}

/// Webwork's part of a run request, as sendable primitives — carried as the
/// `payload` of a `D4rtRunRequest`.
///
/// A class rather than a bare map so the two ends share one spelling of every
/// key.
class WebworkScriptPayload {
  final Map<String, Object?> snapshot;
  final bool dcliBridges;

  /// Whether the D35 agents corpus is registered for this run (D32 §4.3.1).
  ///
  /// Beside [dcliBridges] because it is the same kind of fact — which
  /// libraries the interpreter this run uses has been furnished with — and the
  /// two together are the interpreter's key: two gated corpora make four
  /// interpreters, not two.
  final bool agentsApi;

  /// How the run's document names itself to the agents corpus. Null when the
  /// caller had no locator to give.
  final String? documentLocator;

  /// Whether the script's own `document` is the D35 §4 scope-bound proxy —
  /// true for an **agent-initiated** run (`ScriptProfile.agent`). A
  /// user-initiated run's handle is D32's decision and stays whole (§4.7).
  /// The agents corpus is scoped either way: every agent tool call is.
  final bool scopedDocument;

  /// The §6.2 mutation budget.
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
  /// `ScriptContext` states the run it belongs to. The deadline is enforced by
  /// the owner, which is the only side that can stop a synchronous run.
  final ScriptProfile profile;
  final int timeoutMs;

  const WebworkScriptPayload({
    required this.snapshot,
    required this.dcliBridges,
    required this.agentsApi,
    required this.budget,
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

  /// The interpreter this run must use: a registered corpus cannot be
  /// withdrawn, so an interpreter is identified by **every** corpus it has
  /// been furnished with.
  (bool, bool) get bridgeSet => (dcliBridges, agentsApi);

  Map<String, Object?> toMap() => {
    'snapshot': snapshot,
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

  static WebworkScriptPayload fromMap(Map<Object?, Object?> map) =>
      WebworkScriptPayload(
        snapshot: Map<String, Object?>.from(map['snapshot']! as Map),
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

/// The delegate the worker isolate builds. Top-level because it crosses
/// `Isolate.spawn`.
D4rtWorkerDelegate<Object?> webworkScriptWorkerDelegate() =>
    WebworkScriptWorkerDelegate();

/// Webwork's side of the resident worker: the replica, the DOM, the agents
/// corpus' context and the bridges.
class WebworkScriptWorkerDelegate extends D4rtWorkerDelegate<Object?> {
  /// What the registered bridges read. Repointed per run.
  WebworkScriptRunScope? _current;
  WebworkScriptPayload? _payload;

  @override
  void begin(D4rtWorkerRun run) {
    final request = WebworkScriptPayload.fromMap(run.payload);
    _payload = request;
    final replica = webworkDecodeDocumentSnapshot(request.snapshot);
    final sink = WebworkReplicaDomSink(
      replica,
      (command) => run.send(WebworkScriptChannel.command, command.toMap()),
      budget: request.budget,
      // D3 §2.2: a child slot into another storage backend is refused here,
      // at the script's own call, as well as again by the owner.
      documentLocator: request.documentLocator,
    );
    // D32 §2.1 / §2.2: what the owner lends this run. It lists the other open
    // documents and lends none of them — the owner is across the port and
    // every DOM call is synchronous — and its save is a command the owner
    // performs once the run has kept its writes.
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
    // D35 §4: the proxy is the only handle an agent tool call receives, so the
    // agents corpus gets it whatever the profile; the script's own `document`
    // gets it when an agent started the run. The tool calls' proxy is lent no
    // save: an agent proposes, the user commits.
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
      args: run.request.arguments,
    );
    // Every tool call the script makes is recorded (D35 §6.3); the owner holds
    // the log, so each batch goes back as it is made.
    final audit = AgentMemoryAuditLog();
    audit.appended.listen(
      (batch) => run.send(WebworkScriptChannel.audit, [
        for (final entry in batch) entry.toMap(),
      ]),
    );
    _current = WebworkScriptRunScope(
      output: run.emit,
      context: scriptContext,
      agents: WebworkAgentToolContext(
        audit: audit,
        documents: [
          WebworkAgentDocument(
            locator: request.documentLocator ?? webworkCurrentDocumentLocator,
            dom: scoped,
            document: replica,
            // Its writes are forwarded as they are made; the run's one group
            // on the owner is what rolls them back (D35 §3.1, §3.5).
            replica: true,
          ),
        ],
        // D35 §5: consent is per invocation and default-false, and a script is
        // never an invocation that carries it. This is the second half of the
        // §2 recursion guard — the first is that `webwork_run_script` is not in
        // the script presentation at all — and it is what refuses
        // `webwork_create_script_section` with `run: true`.
        invocation: webworkAgentInvocation(),
      ),
    );
  }

  @override
  Object? interpreterKey(D4rtWorkerRun run) => _payload!.bridgeSet;

  @override
  void furnish(D4rt interpreter, Object? key) {
    final (dcliBridges, agentsApi) = key! as (bool, bool);
    webworkGrantScriptPermissions(interpreter);
    registerWebworkScriptBridges(
      interpreter,
      // The supplier, not the scope: this interpreter serves every later run
      // too, and each has its own replica.
      () => _current!,
      // Only the two flags the worker can act on — the corpora it registers.
      // The rest of the resolved set is enforced where it applies: `timeout`
      // by the owner's deadline (a process cannot reliably stop itself) and
      // `allowSave` at the save call.
      ScriptPermissions(
        dcliBridges: dcliBridges,
        agentsApi: agentsApi,
        allowSave: false,
        timeout: Duration.zero,
      ),
    );
  }

  @override
  void end(D4rtWorkerRun run) {
    // Dropped as soon as the run ends, so a resident interpreter does not pin
    // the previous run's replica — and so a stray access between runs fails
    // loudly instead of reading a document nobody is editing.
    _current = null;
    _payload = null;
  }

  /// The §6.2 budget failure — the one §6.2 mechanism a user can act on.
  ///
  /// A script's overrun happens inside an interpreted frame, and d4rt reports
  /// it as `RuntimeD4rtException: Runtime Error: Unexpected error: <the
  /// original's toString()>`. The discriminator is the exception **type's own
  /// name**, embedded verbatim in the wrapper, rather than a phrase from its
  /// sentence or a guess from the mutation count — a script may legitimately
  /// make exactly `budget` writes and then fail for an unrelated reason.
  @override
  D4rtWorkerFailure? recognise(Object error) {
    if (error is WebworkDomBudgetException) {
      // Raised into Dart code directly, outside any interpreted frame, so the
      // interpreter's last trace describes some earlier error.
      return D4rtWorkerFailure(
        error.toString(),
        kind: 'budget',
        withFrames: false,
      );
    }
    const marker = 'WebworkDomBudgetException';
    final message = error.toString();
    final at = message.indexOf(marker);
    if (at < 0) return null;
    return D4rtWorkerFailure(message.substring(at), kind: 'budget');
  }
}
