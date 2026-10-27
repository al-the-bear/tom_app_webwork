/// Webwork's side of the D35 §3.1 tool contract: the error codes only a
/// document surface has, the document a call may reach, and the context the
/// ten tools run against.
///
/// The framework is `tom_core_agentic`'s `agent_tools.dart`: the argument schema, the tool and
/// its `call` (validation, the declared write, the §6 audit recording), the
/// registry and its presentations. Webwork supplies what is about documents.
///
/// **A write goes through the DOM, never through the model.** A tool reaches
/// [WebworkAgentDocument.dom] for every mutation. The raw [WebworkDocument] is
/// held privately here and surfaces only as the two *read* walks D35 §3.2 says
/// the read tools reuse rather than reimplement ([WebworkAgentDocument.toc],
/// [WebworkAgentToolContext.search]) — because in a worker isolate the model is
/// a replica, and a write that did not pass the sink would never reach the
/// owner (seams S8, S9, S10).
library;

import 'dart:async';
import 'dart:convert';

import 'package:tom_core_agentic/agent_tools.dart';

import '../model/document.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../scripting/dom.dart';
import '../scripting/dom_command.dart';
import '../scripting/script_host_contract.dart';
import '../scripting/script_permissions.dart';
import '../scripting/script_splice.dart';
import '../search/search.dart';
import '../settings/scripting_settings.dart';
import '../toc/toc.dart';
import 'agent_audit.dart';
import 'agent_scope.dart';

/// The D35 §3.6 codes only a document surface has, beside the general ones
/// of [AgentToolErrorCode].
abstract final class WebworkAgentErrorCodes {
  /// A write whose transitive effect would reach a section not present in the
  /// handle (§4.4). Says exactly that, and never says `password`.
  static const subtreeNotFullyVisible = AgentToolErrorCode(
    'E_SUBTREE_NOT_FULLY_VISIBLE',
    'subtree-not-fully-visible',
  );

  /// Execution is not enabled for this invocation (§5).
  static const scriptExecutionDisabled = AgentToolErrorCode(
    'E_SCRIPT_EXECUTION_DISABLED',
    'script-execution-disabled',
  );

  /// The script threw or exceeded a budget; the run was rolled back.
  static const scriptFailed = AgentToolErrorCode(
    'E_SCRIPT_FAILED',
    'script-failed',
    isFailure: true,
  );

  /// The document's effective AI state is off (D13 §4 rule 2).
  static const aiDisabled = AgentToolErrorCode('E_AI_DISABLED', 'ai-disabled');

  /// The whole §3.6 set a Webwork tool can refuse with — the general codes
  /// and the four above. Closed: a tool refuses with nothing else.
  static const all = [
    AgentToolErrorCode.invalidArgument,
    AgentToolErrorCode.notFound,
    AgentToolErrorCode.outOfScope,
    AgentToolErrorCode.readOnly,
    subtreeNotFullyVisible,
    scriptExecutionDisabled,
    scriptFailed,
    AgentToolErrorCode.transactionFailed,
    aiDisabled,
  ];
}

/// One document a tool call may reach.
///
/// [dom] is the write door and the only one; the model behind it never leaves
/// this object. [toc] is the D2 §6 walk, reused rather than reimplemented.
class WebworkAgentDocument {
  /// How a caller names this document. Non-null so a locator can be echoed and
  /// passed back; a run that has no real locator is given
  /// [webworkCurrentDocumentLocator], which is visibly not a path.
  final String locator;

  /// The D35 §4 scope-bound proxy — typed as such, so an ordinary
  /// [WebworkDom] cannot be handed to a tool by mistake (§4.1).
  final WebworkScopedDom dom;

  /// Whether writes are accepted. Distinct from the invocation's
  /// [AgentScope.allowWrite], which is a property of the invocation rather
  /// than of one document.
  final bool writable;

  /// Whether [dom] writes a **replica** whose writes are forwarded to their
  /// owner as they are made — a script's agents corpus, in the worker isolate.
  ///
  /// A replica cannot roll back a write it has already forwarded, so a call
  /// over one opens no group of its own (D35 §3.1 step 4): its writes are
  /// steps of the script run's one group on the owner (§3.5), which is the
  /// unit that rolls back.
  final bool replica;

  final WebworkDocument _document;

  WebworkAgentDocument({
    required this.locator,
    required this.dom,
    required WebworkDocument document,
    this.writable = true,
    this.replica = false,
  }) : _document = document;

  /// Runs [body] — one write tool call's writes — as **one** D2 §7 group on
  /// this document (D35 §3.1 step 4): one undo entry, or nothing if [body]
  /// throws. Inside an enclosing group (an agent run's, D31 §3.1) it is a
  /// step of that group, as every nested group is.
  ///
  /// Over a [replica], [body] runs as it is: see [replica].
  T runCallGroup<T>(String label, T Function() body) =>
      replica ? body() : _document.runGroup(label, body);

  /// Runs [body] as **one** D2 §7 group on this document — every write it
  /// makes, a script run's included, is one undo entry, or none if [body]
  /// throws (D35 §3.3: `webwork_create_script_section` with `run: true`).
  ///
  /// A group, not a write door: the writes still go through [dom].
  Future<T> runAsOneGroup<T>(String label, Future<T> Function() body) =>
      _document.runGroupAsync(label, body);

  /// The root section's headline — what D35 §3.2 calls a document's `title`.
  String get title => _document.sections[_document.rootId]?.headline ?? '';

  /// The sections the proxy carries — an absent section is not counted, or
  /// the count would be a way to learn it exists (§4.2).
  int get sectionCount => dom.currentDocument.sections.length;

  /// The D2 §6 headline walk, less every entry the proxy leaves out. One walk
  /// (seam S10): the tool filters what this returns rather than walking again
  /// with different arguments.
  List<WebworkTocEntry> toc() => [
    for (final entry in const WebworkTocVisitor().headlines(_document))
      if (!hides(entry.sectionId)) entry,
  ];

  /// Whether the proxy leaves out the section [id] names (D35 §4.1). An id
  /// that names nothing is not "hidden" — it is simply absent, and the same
  /// answer comes back either way from every tool.
  bool hides(String id) {
    final section = _document.sections[id];
    return section != null && const WebworkDomScope().hides(section);
  }
}

/// The name Webwork's agent tools are presented under — the in-process MCP
/// server's `serverInfo.name`, and the Agent SDK tool server the model sees
/// them on as `mcp__webwork__<tool>`.
const webworkAgentServerName = 'webwork';

/// The locator a run carries when nobody supplied one.
///
/// Deliberately not path-shaped: a caller may echo it back, and a string that
/// looked like a file name would invite one to be constructed.
const webworkCurrentDocumentLocator = '(current document)';

/// What one invocation may reach, and what it is allowed to do (D35 §3.1).
///
/// The invocation carries the D31 §2.1 [scope], which the one guard reads
/// through [admit], and [allowExecution]. The D13 §4 rule 2 AI gate is a per-document verdict
/// and is asked of [withholding] — the D13 §4.2 context resolver the shell's
/// prompts are assembled through, so "AI is off for this document" is **one
/// rule** whether a prompt or a tool is asking. [admits] is the one place it
/// is asked.
class WebworkAgentToolContext extends AgentToolContext {
  /// Every document offered to this invocation, AI-off ones included: a call
  /// that names one is told why it is refused rather than told it does not
  /// exist. What a call may *discover* is [reachable].
  final List<WebworkAgentDocument> documents;

  /// D13 §4.2's withholding resolver, or null when nothing is withheld — a
  /// script's own agents corpus, whose one document is the one it runs in.
  ///
  /// Asked per call, by locator, never cached: a document's opt-out can change
  /// between two calls of one run.
  final WebworkWithholdingResolver? withholding;

  WebworkAgentToolContext({
    required this.documents,
    required super.invocation,
    required super.audit,
    this.withholding,
  });

  /// The §6 entry names a call's target by these arguments, first present wins.
  @override
  List<String> get auditTargetKeys => const [
    'sectionId',
    'parentId',
    'documentLocator',
  ];

  @override
  String get auditLocatorKey => 'documentLocator';

  /// A section a call created is named `sectionId` in its result.
  @override
  List<String> get createdIdKeys => const ['sectionId'];

  /// §6.3: every DOM write a call makes is one mutation entry. The writes are
  /// seen at [webworkApplyDomCommand], the one function every DOM write runs
  /// through on both sides of the isolate boundary, so an agent-initiated
  /// script run — whose writes the owner replays inside the caller's zone — is
  /// observed by the call that started it.
  @override
  Map<Object?, Object?> callZoneValues(AgentAuditRecording recording) => {
    webworkDomCommandObserverKey: (WebworkDomCommand command) =>
        recording.recordMutation(command.kind.name, _mutationTarget(command)),
  };

  static String? _mutationTarget(WebworkDomCommand command) {
    final args = command.args;
    for (final key in const ['id', 'sectionId', 'parentId', 'fromParentId']) {
      if (args[key] is String) return args[key]! as String;
    }
    return null;
  }

  /// D13 §4 rule 2 for [document]: false when its effective AI state is off.
  bool admits(WebworkAgentDocument document) =>
      !(withholding?.withholds(document.locator) ?? false);

  /// The documents a call may discover — listed, searched without a `scope`
  /// (D35 §3.2). A document whose effective AI state is off is not among
  /// them: its title and its section count are its content too.
  List<WebworkAgentDocument> get reachable => [
    for (final document in documents)
      if (admits(document)) document,
  ];

  /// D31 §2.2 — passes the section [id] in [document] through the one guard,
  /// gates 1 → 5 in the fixed order, and answers it, or refuses.
  ///
  /// A target is guarded as **written** when the running tool declares
  /// `isWrite` and as read otherwise — the declaration, not the call site,
  /// decides (and outside any tool call, as written: the stricter).
  ///
  /// * an id the document does not hold — `E_NOT_FOUND`;
  /// * gate 1, a section the proxy leaves out — the **same** `E_NOT_FOUND`
  ///   (D35 §4.3), the audit told `password-excluded`;
  /// * gate 2 — `E_READ_ONLY`;
  /// * gates 3 and 4 — `E_OUT_OF_SCOPE`, naming the gate and never the
  ///   target's type (§3.6).
  WebworkSection admit(WebworkAgentDocument document, String id) {
    final section = document._document.sections[id];
    if (section == null) {
      throw const AgentToolException(
        AgentToolErrorCode.notFound,
        'No such section.',
      );
    }
    _refuse(guard(webworkGuardTarget(section)));
    return section;
  }

  /// [admit] for a section about to be created as [type] under [parentId]:
  /// gates 1 to 4 against the new section. Gate 4 admits it through its
  /// parent — a new section has no id a scope could have named.
  void admitCreating(WebworkSectionType type, {String? parentId}) =>
      _refuse(guard(webworkCreatingTarget(type, parentId: parentId)));

  /// Whether a read may return the section [id] of [document] — the guard,
  /// asked without refusing, for the reads that enumerate (search, the table
  /// of contents): an entry the guard would refuse is left out, as an entry
  /// the proxy does not carry is.
  bool showsSection(WebworkAgentDocument document, String id) {
    final section = document._document.sections[id];
    return section != null && shows(webworkGuardTarget(section));
  }

  /// A script run reaches the **whole** proxy, not the targets a call names,
  /// so it runs only under a scope that admits every section the proxy
  /// carries ([webworkScopeCoversWholeHandle]). A narrower scope refuses it
  /// at the gate it narrows: 3 for types, then 4 for ids.
  void admitWholeHandle() {
    if (webworkScopeCoversWholeHandle(scope)) return;
    if (!webworkScopeKinds.every(scope.admitsKind)) {
      _refuse(AgentScopeGate.kind);
    }
    if (scope.allowedIds != null) _refuse(AgentScopeGate.id);
  }

  static void _refuse(AgentScopeGate? gate) {
    switch (gate) {
      case null:
        return;
      case AgentScopeGate.excluded:
        // Gate 1 here is the password exclusion; the caller is told the
        // section does not exist, the §6 trail is told the truth (§4.3).
        throw const AgentToolException(
          AgentToolErrorCode.notFound,
          'No such section.',
          gate: AgentScopeGate.excluded,
          auditReason: webworkAuditPasswordExcluded,
        );
      case AgentScopeGate.write:
        throw const AgentToolException(
          AgentToolErrorCode.readOnly,
          'This invocation is read-only.',
          gate: AgentScopeGate.write,
        );
      case AgentScopeGate.kind:
        throw const AgentToolException(
          AgentToolErrorCode.outOfScope,
          'Refused at gate 3 (type): the target is outside this '
          "invocation's scope.",
          gate: AgentScopeGate.kind,
        );
      case AgentScopeGate.id:
        throw const AgentToolException(
          AgentToolErrorCode.outOfScope,
          'Refused at gate 4 (id): the target is outside this '
          "invocation's scope.",
          gate: AgentScopeGate.id,
        );
    }
  }

  /// The document [locator] names.
  ///
  /// A null locator resolves to the only open document when there is exactly
  /// one — which is always the case for a script run, whose run is scoped to
  /// one document by construction, and is never the case for an agent holding
  /// several open. So the rule is one sentence rather than a per-presentation
  /// default.
  WebworkAgentDocument resolve(String? locator) {
    final document = _resolve(locator);
    // The §6 entry names the document the call reached, however it was named.
    agentAuditResolved(document.locator);
    if (!admits(document)) {
      throw const AgentToolException(
        WebworkAgentErrorCodes.aiDisabled,
        'AI is turned off for this document.',
      );
    }
    return document;
  }

  /// Runs [body] with every offered document's writes collected into one
  /// group per document, labelled [label] (D35 §7.4, D31 §3.1).
  ///
  /// The run is **atomic across documents**: if [body] throws, every group is
  /// rolled back newest-first and nothing it wrote remains anywhere; if it
  /// returns, each document that was written holds exactly one undo entry for
  /// the whole run.
  @override
  Future<T> runAtomically<T>(String label, Future<T> Function() body) {
    Future<T> nest(int i) => i == documents.length
        ? body()
        : documents[i]._document.runGroupAsync(label, () => nest(i + 1));
    return nest(0);
  }

  /// A context over **copies** of the offered documents, for the D31 §3.2 dry
  /// run: the same invocation and the same proxy rules, a scratch audit log,
  /// and nothing a call does reaching the real documents.
  ///
  /// Always the base context, so a script step is never executed by a dry run
  /// — simulating code means running it.
  @override
  WebworkAgentToolContext dryRunCopy() => WebworkAgentToolContext(
    invocation: invocation,
    audit: AgentMemoryAuditLog(),
    withholding: withholding,
    documents: [
      for (final document in documents)
        () {
          final copy = document._document.clone();
          return WebworkAgentDocument(
            locator: document.locator,
            dom: WebworkScopedDom(
              copy,
              WebworkLocalDomSink(copy, documentLocator: document.locator),
            ),
            document: copy,
            writable: document.writable,
          );
        }(),
    ],
  );

  WebworkAgentDocument _resolve(String? locator) {
    if (documents.isEmpty) {
      throw const AgentToolException(
        AgentToolErrorCode.notFound,
        'No document is open.',
      );
    }
    if (locator == null) {
      if (documents.length == 1) return documents.single;
      throw const AgentToolException(
        AgentToolErrorCode.invalidArgument,
        'Argument "documentLocator" is required when more than one document '
        'is open.',
        argument: 'documentLocator',
      );
    }
    for (final document in documents) {
      if (document.locator == locator) return document;
    }
    throw AgentToolException(
      AgentToolErrorCode.notFound,
      'No document "$locator".',
    );
  }

  /// The D2 §5 index, over the [reachable] documents.
  /// A query whose `scope` names an AI-off document never gets here: the
  /// tool resolves each locator first, and that refuses.
  ///
  /// Built per query rather than held, because a tool call may follow a write
  /// the same run made: an index built once at construction would answer about
  /// the document as it was when the run started. Incremental maintenance via
  /// `WebworkSearch.follow` would fix that and costs a subscription this object
  /// would then have to own and dispose — a lifecycle for a saving nobody has
  /// measured a need for.
  List<WebworkSearchEntry> search(WebworkSearchQuery query) {
    final index = WebworkSearch();
    final documents = reachable;
    for (final document in documents) {
      index.addDocument(document.locator, document._document);
    }
    // The index covers every section, as it must for the user; the answer
    // leaves out what the guard refuses a read of — what the proxy does not
    // carry (gate 1: by headline too, and under a `type:` filter too, D35
    // §4.1) and what the scope does not reach (gates 3 and 4).
    final byLocator = {for (final d in documents) d.locator: d};
    return [
      for (final entry in index.query(query))
        if (byLocator[entry.documentLocator] case final document?
            when showsSection(document, entry.sectionId))
          entry,
    ];
  }

  /// Runs a D33 `script` section (§3.5).
  ///
  /// The base implementation refuses, because the base context grants no
  /// execution consent. A presentation that has a script host and an
  /// invocation that carries consent overrides it; the **script** presentation
  /// never does, and does not need to — `webwork_run_script` is not in its tool
  /// set at all.
  FutureOr<Object?> runScriptSection(
    WebworkAgentDocument document,
    String sectionId,
    List<Object?> arguments,
  ) => throw const AgentToolException(
    WebworkAgentErrorCodes.scriptExecutionDisabled,
    'Script execution is not enabled for this invocation.',
  );
}

/// A context that runs `webwork_run_script` on a D32 host (D35 §3.5).
///
/// The run is **agent-initiated**: `ScriptProfile.agent`, so its document is
/// the §4 proxy and neither the dcli nor the agents corpus is registered, and
/// it is bounded by the invocation's step and wall-clock budgets — exceeding
/// either aborts it and rolls it back. A failed run is `E_SCRIPT_FAILED`.
///
/// The tools check `allowScriptExecution` before they get here; this checks it
/// again, because a context that runs code must not depend on every caller
/// having checked.
class WebworkHostedAgentToolContext extends WebworkAgentToolContext {
  final WebworkScriptHost host;

  /// The D3 §1.2 `scripting` group — the ceiling a run's permissions resolve
  /// under, as for any run.
  final ScriptingPermissionSet settings;

  /// D35 §8.3 / D13 §3: what a run returns to the model — its `returnValue`
  /// and `log[]` — is a send of document-derived content, and is truncated to
  /// this budget, the provider's `maxContextTokens`, with the elision stated
  /// in the result rather than done silently.
  final int maxResultTokens;

  WebworkHostedAgentToolContext({
    required this.maxResultTokens,
    required super.documents,
    required super.invocation,
    required super.audit,
    super.withholding,
    required this.host,
    this.settings = ScriptingPermissionSet.empty,
  });

  @override
  Future<Object?> runScriptSection(
    WebworkAgentDocument document,
    String sectionId,
    List<Object?> arguments,
  ) async {
    if (!allowExecution) {
      throw const AgentToolException(
        WebworkAgentErrorCodes.scriptExecutionDisabled,
        'Script execution is not enabled for this invocation.',
      );
    }
    final section = document._document.sections[sectionId];
    if (section == null || document.hides(sectionId)) {
      throw AgentToolException(
        AgentToolErrorCode.notFound,
        'No such section.',
        auditReason: section == null ? null : webworkAuditPasswordExcluded,
      );
    }
    // D33 §6.3: what runs is the source with its extracted parts put back,
    // exactly as a user's run of the same section would.
    final spliced = webworkSpliceScript(section);
    // §6.3: the run's own writes are observed by the call that started it —
    // the owner replays them inside this zone — and framed by the entries the
    // report below adds.
    agentAuditExecutionStarted();
    final result = await host.run(
      WebworkScriptRun(
        document: document._document,
        documentLocator: document.locator,
        source: WebworkScriptSource(
          source: spliced.source,
          sectionId: sectionId,
        ),
        profile: ScriptProfile.agent,
        settings: settings,
        arguments: arguments,
        stepBudget: invocation.stepBudget,
        timeBudget: invocation.timeBudget,
      ),
    );
    final log = [for (final line in result.output.lines) line.text];
    final mutationCount = result.record.mutationCount;
    final sourceHash = result.record.sourceHash;
    agentAuditExecution(
      AgentAuditExecution(
        programId: sectionId,
        programSha256: sourceHash.isEmpty ? null : sourceHash,
        outcome: result.ok
            ? AgentAuditOutcome.applied
            : mutationCount > 0
            ? AgentAuditOutcome.rolledBack
            : AgentAuditOutcome.failed,
        mutationCount: mutationCount,
        // A size, never the text (§6.2).
        logBytes: utf8.encode(log.join('\n')).length,
      ),
    );
    if (!result.ok) {
      // §3.5: the failed step is the one the run did not complete — one past
      // the mutations it had applied, which are now rolled back.
      final step = mutationCount + 1;
      throw AgentToolException(
        WebworkAgentErrorCodes.scriptFailed,
        'The script run failed at step $step and was rolled back: '
        '${result.error?.message ?? 'it did not complete.'}',
        step: step,
      );
    }
    return {
      'outcome': 'ok',
      ...webworkBoundScriptResult(
        result.value,
        log,
        maxTokens: maxResultTokens,
      ),
      'mutationCount': result.record.mutationCount,
    };
  }
}

/// Bounds a script run's `returnValue` and `log[]` to [maxTokens] (D35 §8.3,
/// at D13 §3's four characters to a token).
///
/// The return value comes first, because it is what the caller asked the run
/// for; the log fills what is left, oldest line first. What does not fit is
/// **counted**, never silently dropped: `returnValueElided` when the value
/// alone is over budget, `logElided` with the number of lines left out.
Map<String, Object?> webworkBoundScriptResult(
  Object? value,
  List<String> log, {
  required int maxTokens,
}) {
  var budget = maxTokens * 4;
  final out = <String, Object?>{};
  if (value != null) {
    final size = jsonEncode(value).length;
    if (size <= budget) {
      out['returnValue'] = value;
      budget -= size;
    } else {
      out['returnValueElided'] = true;
    }
  }
  final kept = <String>[];
  for (final line in log) {
    if (line.length + 1 > budget) break;
    kept.add(line);
    budget -= line.length + 1;
  }
  out['log'] = kept;
  if (kept.length < log.length) out['logElided'] = log.length - kept.length;
  return out;
}

/// The atomic scope over [documents] (D13 §7): nested D2 §7 asynchronous
/// groups, outermost first, so a throw anywhere rolls every one of them back.
///
/// What a proposal outside an agent run — an editor AI action — is kept or
/// discarded through by [AgentPreviewThenApply.run].
AgentAtomicScope webworkAtomicOver(List<WebworkDocument> documents) =>
    (label, body) {
      Future<void> nest(int i) => i == documents.length
          ? body()
          : documents[i].runGroupAsync(label, () => nest(i + 1));
      return nest(0);
    };
