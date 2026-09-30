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

import '../model/document.dart';
import '../scripting/script_host.dart';
import '../scripting/script_permissions.dart';
import '../scripting/script_splice.dart';
import 'agent_invocation.dart';
import '../scripting/dom.dart';
import '../search/search.dart';
import '../toc/toc.dart';

/// The D35 §3.6 normative error set. A caller-visible error is a **refusal,
/// not a negotiation**: no code here carries a hint that would let a caller
/// construct a call that escalates its own permissions.
enum WebworkAgentErrorCode {
  /// Schema violation, unknown tool, unknown type, malformed query.
  invalidArgument('E_INVALID_ARGUMENT'),

  /// The target id does not exist **in this handle**. Identical whether the id
  /// is unknown or is a structurally absent section (§4.3), so the surface is
  /// not an existence oracle.
  notFound('E_NOT_FOUND'),

  /// D31 §2 gate 3/4 — outside the invocation scope. Names the failed gate,
  /// never the target's type.
  outOfScope('E_OUT_OF_SCOPE'),

  /// D31 §2 gate 2 — a write under a read-only invocation.
  readOnly('E_READ_ONLY'),

  /// A write whose transitive effect would reach a section not present in the
  /// handle (§4.4). Says exactly that, and never says `password`.
  subtreeNotFullyVisible('E_SUBTREE_NOT_FULLY_VISIBLE'),

  /// Execution is not enabled for this invocation (§5).
  scriptExecutionDisabled('E_SCRIPT_EXECUTION_DISABLED'),

  /// The script threw or exceeded a budget; the run was rolled back.
  scriptFailed('E_SCRIPT_FAILED'),

  /// A mutation step failed; the group was rolled back.
  transactionFailed('E_TRANSACTION_FAILED'),

  /// The document's effective AI state is off (D13 §4 rule 2).
  aiDisabled('E_AI_DISABLED');

  const WebworkAgentErrorCode(this.wire);

  /// The stable `E_…` spelling every presentation reports.
  final String wire;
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

  const WebworkAgentToolException(this.code, this.message, {this.argument});

  Map<String, Object?> toMap() => {
        'code': code.wire,
        'message': message,
        if (argument != null) 'argument': argument,
      };

  @override
  String toString() => '${code.wire}: $message'
      '${argument == null ? '' : ' (argument: $argument)'}';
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

  final WebworkAgentToolInvoke invoke;

  const WebworkAgentTool({
    required this.name,
    required this.summary,
    required this.result,
    required this.invoke,
    this.arguments = WebworkToolSchema.empty,
    this.isWrite = false,
    this.needsScriptExecution = false,
  });

  /// Validates, gates, and dispatches — the §3.1 order, in one place so no
  /// presentation can skip a step.
  FutureOr<Object?> call(
    WebworkAgentToolContext context,
    Map<String, Object?> raw,
  ) {
    final validated = arguments.validate(raw);
    if (isWrite && context.readOnly) {
      throw WebworkAgentToolException(
        WebworkAgentErrorCode.readOnly,
        'This invocation is read-only.',
      );
    }
    return invoke(context, validated);
  }

  Map<String, Object?> toJsonSchema() => {
        'name': name,
        'description': summary,
        'inputSchema': arguments.toJsonSchema(),
      };
}

/// A set of tools, rendered by a presentation.
class WebworkAgentToolRegistry {
  final List<WebworkAgentTool> tools;

  const WebworkAgentToolRegistry(this.tools);

  List<String> get names => [for (final tool in tools) tool.name];

  WebworkAgentTool? operator [](String name) {
    for (final tool in tools) {
      if (tool.name == name) return tool;
    }
    return null;
  }

  /// [name]'s tool, or a refusal.
  ///
  /// A tool the *registry* holds but this presentation does not is
  /// indistinguishable from a typo, and deliberately so: §3.6 forbids an error
  /// that tells a caller which call would have worked.
  WebworkAgentTool require(String name) =>
      this[name] ??
      (throw WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'No tool named "$name".',
        argument: 'name',
      ));

  WebworkAgentToolRegistry where(bool Function(WebworkAgentTool) test) =>
      WebworkAgentToolRegistry([
        for (final tool in tools)
          if (test(tool)) tool,
      ]);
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

  /// The root section's headline — what D35 §3.2 calls a document's `title`.
  String get title => _document.sections[_document.rootId]?.headline ?? '';

  /// The sections the proxy carries — an absent section is not counted, or
  /// the count would be a way to learn it exists (§4.2).
  int get sectionCount => dom.document.sections.length;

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
/// The two gates a presentation supplies are [readOnly] and
/// [allowScriptExecution]. The D31 §2 scope gates and the D13 §4 rule 2 AI gate
/// are per-document verdicts, so a presentation that has them overrides
/// [resolve] — which is the one place a document is named, and therefore the
/// only place those verdicts could be reached without being repeated in ten
/// tools.
class WebworkAgentToolContext {
  final List<WebworkAgentDocument> documents;

  /// The D35 §5.1 record this call belongs to — immutable, and the **only**
  /// place `allowScriptExecution` exists.
  final WebworkAgentInvocation invocation;

  WebworkAgentToolContext({
    required this.documents,
    required this.invocation,
  });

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

  /// The D2 §5 index, over the documents this invocation may reach.
  ///
  /// Built per query rather than held, because a tool call may follow a write
  /// the same run made: an index built once at construction would answer about
  /// the document as it was when the run started. Incremental maintenance via
  /// `WebworkSearch.follow` would fix that and costs a subscription this object
  /// would then have to own and dispose — a lifecycle for a saving nobody has
  /// measured a need for.
  List<WebworkSearchEntry> search(WebworkSearchQuery query) {
    final index = WebworkSearch();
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

  WebworkHostedAgentToolContext({
    required super.documents,
    required super.invocation,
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
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.notFound,
        'No such section.',
      );
    }
    // D33 §6.3: what runs is the source with its extracted parts put back,
    // exactly as a user's run of the same section would.
    final spliced = webworkSpliceScript(section);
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
    if (!result.ok) {
      throw WebworkAgentToolException(
        WebworkAgentErrorCode.scriptFailed,
        result.error?.message ?? 'The script run did not complete.',
      );
    }
    return {
      'outcome': 'ok',
      if (result.value != null) 'returnValue': result.value,
      'log': log,
      'mutationCount': result.record.mutationCount,
    };
  }
}
