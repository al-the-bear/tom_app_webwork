/// The D35 §3.1 tool-registry contract: the error set, the argument schema, a
/// tool, the closed registry, and the context a call runs against.
///
/// **One registry, several presentations** (D35 §7.1). A presentation renders
/// the registry; it never extends it. Two exist in wave 1 — the script-facing
/// bridge corpus that `tom_webwork_scripts` registers under `agentsApi`
/// (D32 §4.3.1), and, later, the agent-facing one D35 §7 describes. Both call
/// the same [WebworkAgentTool] objects with the same [WebworkAgentToolContext]
/// shape, which is what keeps "not two definitions" structural rather than a
/// convention.
///
/// **The recursion guard is derived, not written down twice.** D35 §2 forbids a
/// script from reaching the tool surface's execution half, because a script that
/// could call `webwork_run_script` would make the agent → script → agent call
/// graph unbounded. That is expressed here as
/// [WebworkAgentTool.needsScriptExecution] and consumed in exactly one place:
/// [webworkScriptAgentTools] is the registry filtered by it. An eleventh tool
/// that runs a program is therefore excluded from scripts on the day it is
/// added, by the declaration it has to carry anyway.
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

import '../model/document.dart';
import '../scripting/script_host.dart';
import '../scripting/script_permissions.dart';
import '../scripting/script_splice.dart';
import 'agent_audit.dart';
import 'agent_invocation.dart';
import '../scripting/dom.dart';
import '../model/ref_resolver.dart';
import '../search/search.dart';
import '../toc/toc.dart';

/// The D35 §3.6 normative error set. A caller-visible error is a **refusal,
/// not a negotiation**: no code here carries a hint that would let a caller
/// construct a call that escalates its own permissions.
enum WebworkAgentErrorCode {
  /// Schema violation, unknown tool, unknown type, malformed query.
  invalidArgument('E_INVALID_ARGUMENT', 'invalid-argument'),

  /// The target id does not exist **in this handle**. Identical whether the id
  /// is unknown or is a structurally absent section (§4.3), so the surface is
  /// not an existence oracle.
  notFound('E_NOT_FOUND', 'not-found'),

  /// D31 §2 gate 3/4 — outside the invocation scope. Names the failed gate,
  /// never the target's type.
  outOfScope('E_OUT_OF_SCOPE', 'out-of-scope'),

  /// D31 §2 gate 2 — a write under a read-only invocation.
  readOnly('E_READ_ONLY', 'read-only'),

  /// A write whose transitive effect would reach a section not present in the
  /// handle (§4.4). Says exactly that, and never says `password`.
  subtreeNotFullyVisible('E_SUBTREE_NOT_FULLY_VISIBLE', 'subtree-not-fully-visible'),

  /// Execution is not enabled for this invocation (§5).
  scriptExecutionDisabled('E_SCRIPT_EXECUTION_DISABLED', 'script-execution-disabled'),

  /// The script threw or exceeded a budget; the run was rolled back.
  scriptFailed('E_SCRIPT_FAILED', 'script-failed'),

  /// A mutation step failed; the group was rolled back.
  transactionFailed('E_TRANSACTION_FAILED', 'transaction-failed'),

  /// The document's effective AI state is off (D13 §4 rule 2).
  aiDisabled('E_AI_DISABLED', 'ai-disabled');

  const WebworkAgentErrorCode(this.wire, this.auditReason);

  /// The stable `E_…` spelling every presentation reports.
  final String wire;

  /// How the D35 §6 audit trail names a denial with this code, when the
  /// refusal carries no truer reason of its own.
  final String auditReason;
}

/// A refused tool call.
///
/// Thrown rather than returned because a tool's body is ordinary Dart and the
/// alternative — every step returning a result union — would put the refusal
/// check at every call site inside the tool rather than at its edge.
class WebworkAgentToolException implements Exception {
  final WebworkAgentErrorCode code;
  final String message;

  /// The offending argument, when the code is [WebworkAgentErrorCode.invalidArgument]
  /// and one argument is at fault. §3.6 requires that code to name it.
  final String? argument;

  /// The 1-based step that failed, when the code is
  /// [WebworkAgentErrorCode.scriptFailed]: a script run's steps are its D2
  /// mutations, so this is one past the number it applied before it stopped
  /// (D31 §3.1, D35 §3.5). §3.6 requires that code to name it.
  final int? step;

  /// The **true** reason, for the audit trail only (D35 §4.3, §6.2) — for
  /// instance `password-excluded` behind an `E_NOT_FOUND`. Never rendered by
  /// [toMap] or [toString]: the caller's refusal is the same whichever reason
  /// is behind it, or the surface would be an existence oracle.
  final String? _auditReason;

  const WebworkAgentToolException(
    this.code,
    this.message, {
    this.argument,
    this.step,
    String? auditReason,
  }) : _auditReason = auditReason;

  /// What the audit records as the deny reason.
  String get auditReason => _auditReason ?? code.auditReason;

  Map<String, Object?> toMap() => {
        'code': code.wire,
        'message': message,
        if (argument != null) 'argument': argument,
        if (step != null) 'step': step,
      };

  @override
  String toString() => '${code.wire}: $message'
      '${argument == null ? '' : ' (argument: $argument)'}'
      '${step == null ? '' : ' (step: $step)'}';
}

/// The value kinds a declared argument may take.
///
/// A deliberately small set: it is the JSON type system, because §7 renders the
/// same schema as MCP's `inputSchema` and a kind with no JSON spelling could
/// not be rendered.
enum WebworkToolValueType {
  string('string'),
  integer('integer'),
  boolean('boolean'),
  object('object'),
  array('array');

  const WebworkToolValueType(this.jsonName);

  final String jsonName;

  bool accepts(Object value) => switch (this) {
        WebworkToolValueType.string => value is String,
        // `bool` first: in Dart `true is! int`, but the order states the intent.
        WebworkToolValueType.integer => value is int && value is! bool,
        WebworkToolValueType.boolean => value is bool,
        WebworkToolValueType.object => value is Map,
        WebworkToolValueType.array => value is List,
      };
}

/// One declared argument of a tool.
class WebworkToolArgument {
  final String name;
  final WebworkToolValueType type;
  final bool required;
  final String description;

  /// When non-null, the only values this argument accepts. Used for the
  /// section-type argument, whose permitted set is narrower than the enum
  /// (§3.3 — `password` is not a type an agent may create).
  final List<String>? allowed;

  const WebworkToolArgument(
    this.name,
    this.type, {
    this.required = false,
    this.description = '',
    this.allowed,
  });

  Map<String, Object?> toJsonSchema() => {
        'type': type.jsonName,
        if (description.isNotEmpty) 'description': description,
        if (allowed != null) 'enum': allowed,
      };
}

/// A tool's declared argument set, and the validation §3.1 step 1 requires
/// **before any document access**.
class WebworkToolSchema {
  final List<WebworkToolArgument> arguments;

  const WebworkToolSchema(this.arguments);

  static const empty = WebworkToolSchema([]);

  /// [raw], checked and narrowed to the declared keys.
  ///
  /// An **unknown key is refused** rather than ignored. A silently-dropped
  /// argument is the failure this exists to prevent: a caller that misspells
  /// `sectionId` gets a refusal naming the word it typed, not a tool that ran
  /// against a different section.
  ///
  /// A `null` value reads as absence, because a caller assembling a map from
  /// optional fields writes nulls and means "not stated".
  Map<String, Object?> validate(Map<String, Object?> raw) {
    final declared = {for (final a in arguments) a.name: a};
    for (final key in raw.keys) {
      if (!declared.containsKey(key)) {
        throw WebworkAgentToolException(
          WebworkAgentErrorCode.invalidArgument,
          'Unknown argument "$key". Declared: '
          '${declared.keys.join(', ')}.',
          argument: key,
        );
      }
    }
    final out = <String, Object?>{};
    for (final argument in arguments) {
      final value = raw[argument.name];
      if (value == null) {
        if (argument.required) {
          throw WebworkAgentToolException(
            WebworkAgentErrorCode.invalidArgument,
            'Argument "${argument.name}" is required.',
            argument: argument.name,
          );
        }
        continue;
      }
      if (!argument.type.accepts(value)) {
        throw WebworkAgentToolException(
          WebworkAgentErrorCode.invalidArgument,
          'Argument "${argument.name}" must be a '
          '${argument.type.jsonName}, found ${value.runtimeType}.',
          argument: argument.name,
        );
      }
      final allowed = argument.allowed;
      if (allowed != null && !allowed.contains(value)) {
        throw WebworkAgentToolException(
          WebworkAgentErrorCode.invalidArgument,
          'Argument "${argument.name}" must be one of '
          '${allowed.join(', ')}.',
          argument: argument.name,
        );
      }
      out[argument.name] = value;
    }
    return out;
  }

  /// The JSON-Schema object §3.1 declares and §7 renders.
  Map<String, Object?> toJsonSchema() => {
        'type': 'object',
        'properties': {
          for (final argument in arguments)
            argument.name: argument.toJsonSchema(),
        },
        'required': [
          for (final argument in arguments)
            if (argument.required) argument.name,
        ],
        'additionalProperties': false,
      };
}

/// What a tool's body does, once its arguments have been validated.
typedef WebworkAgentToolInvoke = FutureOr<Object?> Function(
  WebworkAgentToolContext context,
  Map<String, Object?> arguments,
);

/// A named, declared document operation (D35 §3.1).
class WebworkAgentTool {
  /// Stable, snake_case, `webwork_`-prefixed.
  final String name;

  final String summary;

  final WebworkToolSchema arguments;

  /// Prose description of the returned shape. Prose rather than a second
  /// schema because nothing validates a result — the caller is the model, and
  /// a schema nobody checks is a claim nobody keeps.
  final String result;

  /// Drives the D31 §2 guard write gate.
  final bool isWrite;

  /// Drives the §5 consent gate — **and** the §2 recursion guard, because
  /// [webworkScriptAgentTools] is this registry filtered by it.
  final bool needsScriptExecution;

  /// The body. Private, so the only way to run a tool is [call] — which is
  /// what makes the D35 §6 trail complete by construction rather than by
  /// every presentation remembering to record.
  final WebworkAgentToolInvoke _invoke;

  const WebworkAgentTool({
    required this.name,
    required this.summary,
    required this.result,
    required WebworkAgentToolInvoke invoke,
    this.arguments = WebworkToolSchema.empty,
    this.isWrite = false,
    this.needsScriptExecution = false,
  }) : _invoke = invoke;

  /// Validates, gates, and dispatches — the §3.1 order, in one place so no
  /// presentation can skip a step.
  ///
  /// It is also where the D35 §6 audit entry is made — around all three steps,
  /// so a call refused by validation, by a gate or by its own body is recorded
  /// exactly as an applied one is, and no presentation can skip the trail.
  FutureOr<Object?> call(
    WebworkAgentToolContext context,
    Map<String, Object?> raw,
  ) =>
      WebworkAuditRecording.run(this, context, raw, () {
        final validated = arguments.validate(raw);
        if (isWrite && context.readOnly) {
          throw WebworkAgentToolException(
            WebworkAgentErrorCode.readOnly,
            'This invocation is read-only.',
          );
        }
        return _invoke(context, validated);
      });

  Map<String, Object?> toJsonSchema() => {
        'name': name,
        'description': summary,
        'inputSchema': arguments.toJsonSchema(),
      };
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

  /// Whether writes are accepted. Distinct from
  /// [WebworkAgentToolContext.readOnly], which is a property of the invocation
  /// rather than of one document.
  final bool writable;

  final WebworkDocument _document;

  WebworkAgentDocument({
    required this.locator,
    required this.dom,
    required WebworkDocument document,
    this.writable = true,
  }) : _document = document;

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

/// The locator a run carries when nobody supplied one.
///
/// Deliberately not path-shaped: a caller may echo it back, and a string that
/// looked like a file name would invite one to be constructed.
const webworkCurrentDocumentLocator = '(current document)';

/// What one invocation may reach, and what it is allowed to do (D35 §3.1).
///
/// The two gates the invocation carries are [readOnly] and
/// [allowScriptExecution]. The D13 §4 rule 2 AI gate is a per-document verdict
/// and is asked of [withholding] — the D13 §4.2 context resolver the shell's
/// prompts are assembled through, so "AI is off for this document" is **one
/// rule** whether a prompt or a tool is asking. [admits] is the one place it
/// is asked.
class WebworkAgentToolContext {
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

  /// The D35 §5.1 record this call belongs to — immutable, and the **only**
  /// place `allowScriptExecution` exists.
  final WebworkAgentInvocation invocation;

  /// Where every call made through this context is recorded (D35 §6).
  final WebworkAuditLog audit;

  WebworkAgentToolContext({
    required this.documents,
    required this.invocation,
    required this.audit,
    this.withholding,
  });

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

  int _undoChain = 0;

  /// The next position in this invocation's undo chain — the `undoRef` of an
  /// applied mutation. One context serves one invocation, so the chain is the
  /// context's.
  int nextUndoRef() => _undoChain++;

  /// D31 §2 gate 2. Every `isWrite` tool refuses under it.
  bool get readOnly => invocation.readOnly;

  /// §5.2. Read from the invocation; a context cannot be told otherwise.
  bool get allowScriptExecution => invocation.allowScriptExecution;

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
    webworkAuditDocumentResolved(document.locator);
    if (!admits(document)) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.aiDisabled,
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
  WebworkAgentToolContext dryRunCopy() => WebworkAgentToolContext(
        invocation: invocation,
        audit: WebworkMemoryAuditLog(),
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
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.notFound,
        'No document is open.',
      );
    }
    if (locator == null) {
      if (documents.length == 1) return documents.single;
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'Argument "documentLocator" is required when more than one document '
        'is open.',
        argument: 'documentLocator',
      );
    }
    for (final document in documents) {
      if (document.locator == locator) return document;
    }
    throw WebworkAgentToolException(
      WebworkAgentErrorCode.notFound,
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
    // The index covers every section, as it must for the user; the proxy's
    // answer leaves out what the proxy does not carry — by headline too, and
    // under a `type:` filter too (D35 §4.1).
    final byLocator = {for (final d in documents) d.locator: d};
    return [
      for (final entry in index.query(query))
        if (!(byLocator[entry.documentLocator]?.hides(entry.sectionId) ??
            false))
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
  ) =>
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.scriptExecutionDisabled,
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
    if (!allowScriptExecution) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.scriptExecutionDisabled,
        'Script execution is not enabled for this invocation.',
      );
    }
    final section = document._document.sections[sectionId];
    if (section == null || document.hides(sectionId)) {
      throw WebworkAgentToolException(
        WebworkAgentErrorCode.notFound,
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
    webworkAuditScriptRunStarted();
    final result = await host.run(WebworkScriptRun(
      document: document._document,
      documentLocator: document.locator,
      source: WebworkScriptSource(source: spliced.source, sectionId: sectionId),
      profile: ScriptProfile.agent,
      settings: settings,
      arguments: arguments,
      stepBudget: invocation.stepBudget,
      timeBudget: invocation.timeBudget,
    ));
    final log = [for (final line in result.output.lines) line.text];
    final mutationCount = result.record.mutationCount;
    final sourceHash = result.record.sourceHash;
    webworkAuditScriptRun(WebworkAuditScriptRun(
      sectionId: sectionId,
      sourceSha256: sourceHash.isEmpty ? null : sourceHash,
      outcome: result.ok
          ? WebworkAuditOutcome.applied
          : mutationCount > 0
              ? WebworkAuditOutcome.rolledBack
              : WebworkAuditOutcome.failed,
      mutationCount: mutationCount,
      // A size, never the text (§6.2).
      logBytes: utf8.encode(log.join('\n')).length,
    ));
    if (!result.ok) {
      // §3.5: the failed step is the one the run did not complete — one past
      // the mutations it had applied, which are now rolled back.
      final step = mutationCount + 1;
      throw WebworkAgentToolException(
        WebworkAgentErrorCode.scriptFailed,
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
