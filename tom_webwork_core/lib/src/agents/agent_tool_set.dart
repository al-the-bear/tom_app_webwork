/// The D35 §3.2–§3.3 tool set: four read tools, six write tools, closed.
///
/// Closed means the list in [webworkAgentTools] is the whole surface. A
/// presentation renders it and never adds to it (§3.1), so a capability that is
/// not here is one no agent and no script can reach, whatever a presentation
/// offers.
///
/// Every write composes D2 §2.3 mutations **through the DOM** (seam S8). None
/// of them touches the model: in a worker isolate the model is a replica, and a
/// write that bypassed the sink would change the replica and never reach the
/// document the user is editing.
library;

import 'dart:async';

import 'package:uuid/uuid.dart';

import '../model/errors.dart';
import '../model/script.dart';
import '../model/password_exclusion.dart';
import '../model/section.dart';
import '../scripting/dom.dart';
import '../search/search.dart';
import '../yaml/section_codec.dart';
import 'agent_audit.dart';
import 'agent_tool.dart';

const _uuid = Uuid();
const _sectionCodec = WebworkSectionCodec();

/// The types an agent may create.
///
/// Every authorable type but `password` — an opaque section (D6 §1) is loaded,
/// never made. D35 §4 makes password sections structurally
/// absent from the surface, so a tool that could *create* one would mint an
/// object the same surface then refuses to show — and §3.3 names exactly this
/// as `E_INVALID_ARGUMENT` ("unknown or non-permitted type").
final List<String> webworkAgentCreatableTypes = [
  for (final type in WebworkSectionType.authorable)
    if (!webworkTypeWithholdsContent(type)) type.name,
];

/// The closed wave-1 registry (D35 §3).
final WebworkAgentToolRegistry webworkAgentTools = WebworkAgentToolRegistry._([
  _listDocuments,
  _getSection,
  _findSections,
  _getToc,
  _createSection,
  _updateSection,
  _moveSection,
  _deleteSection,
  _createScriptSection,
  _runScript,
]);

/// The tools a **script** may call — the registry minus everything that runs a
/// program (D35 §2, D32 §4.3.1).
///
/// Derived rather than listed, which is what makes the agent → script → agent
/// guard structural: a later tool that executes something declares
/// `needsScriptExecution` because §5 requires it to, and is excluded from
/// scripts by that same declaration rather than by somebody remembering.
///
/// `webwork_create_script_section` stays in — authoring a script is not running
/// one, and D35 §3.4's whole point is that the two are separate steps. Its
/// `run: true` is refused by the consent gate, which a script context never
/// grants.
final WebworkAgentToolRegistry webworkScriptAgentTools =
    webworkAgentTools.where((tool) => !tool.needsScriptExecution);

/// The closed D35 §3 registry, or a subset of it — the set of tools a
/// presentation renders.
///
/// **Closed by type** (§3.1, §7.1). The constructor is private to this
/// library, so the only registries that exist are [webworkAgentTools] and what
/// [where] filters out of it. A presentation therefore cannot be handed a
/// registry with a tool the closed set does not hold: there is no value of
/// this type that holds one. `WebworkAgentToolBinding` takes this type, so
/// "renders the registry, never extends it" is a property of a signature
/// rather than of every caller.
final class WebworkAgentToolRegistry {
  final List<WebworkAgentTool> tools;

  WebworkAgentToolRegistry._(List<WebworkAgentTool> tools)
      : tools = List.unmodifiable(tools);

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

  /// Calls the tool [name] names with [arguments] — **the** entry a
  /// presentation uses.
  ///
  /// A name this registry does not hold is refused exactly as [require]
  /// refuses it, and that refusal is recorded too: a call naming a tool that
  /// does not exist is still a call (D35 §6.3), and it is the likeliest shape
  /// of an agent probing the surface.
  FutureOr<Object?> invoke(
    WebworkAgentToolContext context,
    String name,
    Map<String, Object?> arguments,
  ) {
    final tool = this[name];
    if (tool != null) return tool.call(context, arguments);
    return refuse(context, name, arguments, () => require(name));
  }

  /// Refuses a call to [name] with whatever [refusal] throws, **recording**
  /// the refusal as a call — for a presentation that must turn a call away
  /// without running any tool (an unknown name, a run that has already
  /// failed), and must not let it vanish from the §6 trail.
  static FutureOr<Object?> refuse(
    WebworkAgentToolContext context,
    String name,
    Map<String, Object?> arguments,
    Object? Function() refusal,
  ) {
    // Bounded: the name is the caller's string, and the trail records
    // identifiers, not whatever a caller chose to send in their place.
    final recorded = name.length <= 64 ? name : '${name.substring(0, 64)}…';
    return WebworkAuditRecording.run(
      WebworkAgentTool(
        name: recorded,
        summary: '',
        result: '',
        invoke: (_, _) => null,
      ),
      context,
      arguments,
      refusal,
    );
  }

  /// The subset of this registry [test] keeps — the only way to derive a
  /// presentation's tool set (D35-2), and one that can only remove.
  WebworkAgentToolRegistry where(bool Function(WebworkAgentTool) test) =>
      WebworkAgentToolRegistry._([
        for (final tool in tools)
          if (test(tool)) tool,
      ]);
}

// ---------------------------------------------------------------------------
// shared argument declarations
// ---------------------------------------------------------------------------

const _documentLocator = WebworkToolArgument(
  'documentLocator',
  WebworkToolValueType.string,
  description: 'Which open document. May be omitted when only one is open.',
);

const _sectionId = WebworkToolArgument(
  'sectionId',
  WebworkToolValueType.string,
  required: true,
  description: 'UUID of the section.',
);

// ---------------------------------------------------------------------------
// §3.2 read tools
// ---------------------------------------------------------------------------

final _listDocuments = WebworkAgentTool(
  name: 'webwork_list_documents',
  summary: 'List the documents this invocation can reach.',
  result: 'A list of {documentLocator, title, sectionCount, writable}.',
  // D13 §4 rule 2: a document whose effective AI state is off is not listed.
  // Its title and its size are its content, and listing it would tell the
  // model it exists — the opt-out withholds the whole document.
  invoke: (context, arguments) => [
    for (final document in context.reachable)
      {
        'documentLocator': document.locator,
        'title': document.title,
        'sectionCount': document.sectionCount,
        'writable': document.writable && context.scope.allowWrite,
      },
  ],
);

final _getSection = WebworkAgentTool(
  name: 'webwork_get_section',
  summary: 'Read one section as its D1 fragment.',
  arguments: const WebworkToolSchema([
    _documentLocator,
    _sectionId,
    WebworkToolArgument(
      'includeChildren',
      WebworkToolValueType.boolean,
      description: 'Include the child-slot list. Default true.',
    ),
  ]),
  result: 'The D1 §3.1 section fragment.',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final handle =
        _admitted(context, document, arguments['sectionId']! as String);
    // The one fragment producer, which withholds a password section's body at
    // source (format §7.6). Nothing here re-decides that.
    final fragment = _scopedFragment(handle);
    if (arguments['includeChildren'] == false) fragment.remove('children');
    return fragment;
  },
);

final _findSections = WebworkAgentTool(
  name: 'webwork_find_sections',
  summary: 'Search the D2 §5 index across the reachable documents.',
  arguments: const WebworkToolSchema([
    WebworkToolArgument(
      'query',
      WebworkToolValueType.string,
      required: true,
      description: 'Free text; all tokens must match.',
    ),
    WebworkToolArgument(
      'type',
      WebworkToolValueType.string,
      description: 'Restrict to one section type.',
    ),
    WebworkToolArgument(
      'category',
      WebworkToolValueType.string,
      description: 'Restrict to a category and its descendants.',
    ),
    WebworkToolArgument(
      'scope',
      WebworkToolValueType.array,
      description: 'Document locators to search; default all reachable.',
    ),
    WebworkToolArgument(
      'limit',
      WebworkToolValueType.integer,
      description: 'Maximum number of entries returned.',
    ),
  ]),
  result: 'Ranked D2 §5 index entries.',
  invoke: (context, arguments) {
    final typeName = arguments['type'] as String?;
    final type =
        typeName == null ? null : WebworkSectionType.tryParse(typeName);
    if (typeName != null && type == null) {
      throw WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'Argument "type" names no section type: "$typeName".',
        argument: 'type',
      );
    }
    final scope = arguments['scope'] as List?;
    final limit = arguments['limit'] as int?;
    if (limit != null && limit <= 0) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'Argument "limit" must be positive.',
        argument: 'limit',
      );
    }
    // A scope naming a document this invocation cannot reach is refused rather
    // than quietly narrowed to nothing: an empty result and a bad locator are
    // two different answers and a caller cannot tell them apart.
    Set<String>? locators;
    if (scope != null) {
      locators = {};
      for (final raw in scope) {
        if (raw is! String) {
          throw WebworkAgentToolException(
            WebworkAgentErrorCode.invalidArgument,
            'Argument "scope" holds a ${raw.runtimeType}; it is a list of '
            'document locators.',
            argument: 'scope',
          );
        }
        locators.add(context.resolve(raw).locator);
      }
    }
    final entries = context.search(WebworkSearchQuery(
      text: arguments['query']! as String,
      type: type,
      category: arguments['category'] as String?,
      scopeLocators: locators,
    ));
    final capped = limit == null || limit >= entries.length
        ? entries
        : entries.sublist(0, limit);
    return [
      for (final entry in capped)
        {
          'documentLocator': entry.documentLocator,
          'sectionId': entry.sectionId,
          'headline': entry.headline,
          'type': entry.type.name,
          'categories': entry.categoriesVerbatim,
          'categoriesEffective': entry.categoriesEffective.toList()..sort(),
        },
    ];
  },
);

final _getToc = WebworkAgentTool(
  name: 'webwork_get_toc',
  summary: 'The D2 §6 headline table of contents.',
  arguments: const WebworkToolSchema([
    _documentLocator,
    WebworkToolArgument(
      'rootId',
      WebworkToolValueType.string,
      description: 'Start at this section instead of the document root.',
    ),
    WebworkToolArgument(
      'depth',
      WebworkToolValueType.integer,
      description: 'Maximum depth below the start, 0 = the start alone.',
    ),
  ]),
  result: 'A list of {sectionId, headline, depth, path}.',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final rootId = arguments['rootId'] as String?;
    final depth = arguments['depth'] as int?;
    if (depth != null && depth < 0) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'Argument "depth" must not be negative.',
        argument: 'depth',
      );
    }
    // The start point is a target like any other: the guard first (D31 §2.2).
    if (rootId != null) context.admit(document, rootId);
    // One walk, then a filter (seam S10). A second walk parameterised by
    // rootId would be a second traversal of the same tree with its own cycle
    // rule, which is how two answers to one question start. The filter is the
    // guard's read verdict, so an entry outside the scope is left out as an
    // entry the proxy does not carry is.
    final entries = [
      for (final entry in document.toc())
        if (context.shows(document, entry.sectionId)) entry,
    ];
    final out = <Map<String, Object?>>[];
    var matched = false;
    for (final entry in entries) {
      var relative = entry.depth;
      if (rootId != null) {
        // The sections the walk passed through: each hop's parent, then the
        // entry itself.
        final passed = [
          for (final hop in entry.path.hops) hop.parentId,
          entry.sectionId,
        ];
        final at = passed.indexOf(rootId);
        if (at < 0) continue;
        matched = true;
        relative = entry.depth - at;
      }
      if (depth != null && relative > depth) continue;
      out.add({
        'sectionId': entry.sectionId,
        'headline': entry.headline,
        'depth': relative,
        'path': entry.path.toJson(),
        if (entry.unresolved) 'unresolved': true,
      });
    }
    if (rootId != null && !matched) {
      // Not "an empty table of contents": the start point is not in the tree.
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.notFound,
        'No such section.',
      );
    }
    return out;
  },
);

// ---------------------------------------------------------------------------
// §3.3 write tools
// ---------------------------------------------------------------------------

final _createSection = WebworkAgentTool(
  name: 'webwork_create_section',
  summary: 'Create a section, optionally slotting it under a parent.',
  isWrite: true,
  arguments: WebworkToolSchema([
    _documentLocator,
    WebworkToolArgument(
      'type',
      WebworkToolValueType.string,
      required: true,
      description: 'Section type.',
      allowed: webworkAgentCreatableTypes,
    ),
    const WebworkToolArgument(
      'headline',
      WebworkToolValueType.string,
      required: true,
      description: 'The section headline.',
    ),
    const WebworkToolArgument(
      'parentId',
      WebworkToolValueType.string,
      description: 'Slot the new section under this section.',
    ),
    const WebworkToolArgument(
      'index',
      WebworkToolValueType.integer,
      description: 'Position among the parent\'s children; append when absent.',
    ),
    const WebworkToolArgument(
      'content',
      WebworkToolValueType.object,
      description: 'Initial body.',
    ),
  ]),
  result: '{sectionId}',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final parentId = arguments['parentId'] as String?;
    final type = WebworkSectionType.parse(arguments['type']! as String);
    if (parentId != null) _admitted(context, document, parentId);
    context.admitCreating(type, parentId: parentId);
    final id = _uuid.v4();
    _write(document, 'Agent: create section',
        () => document.dom.currentDocument.createSection(
          id: id,
          type: type,
          headline: arguments['headline']! as String,
          content: _bodyOf(arguments['content']),
          parentId: parentId,
          index: arguments['index'] as int?,
        ));
    return {'sectionId': id};
  },
);

final _updateSection = WebworkAgentTool(
  name: 'webwork_update_section',
  summary: 'Change a section\'s headline, body or categories.',
  isWrite: true,
  arguments: const WebworkToolSchema([
    _documentLocator,
    _sectionId,
    WebworkToolArgument('headline', WebworkToolValueType.string),
    WebworkToolArgument('content', WebworkToolValueType.object),
    WebworkToolArgument('categories', WebworkToolValueType.array),
  ]),
  result: 'The updated D1 §3.1 fragment.',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final handle =
        _admitted(context, document, arguments['sectionId']! as String);
    final headline = arguments['headline'] as String?;
    final content = arguments['content'];
    final categories = arguments['categories'] as List?;
    if (headline == null && content == null && categories == null) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'State at least one of "headline", "content" or "categories".',
      );
    }
    // Checked before anything is written: the schema types the list, not its
    // items, and a cast that failed after the headline had landed would leave
    // half a call applied behind an error that names no argument.
    if (categories != null && categories.any((c) => c is! String)) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'Argument "categories" must be a list of strings.',
        argument: 'categories',
      );
    }
    _write(document, 'Agent: update section', () {
      if (headline != null) handle.headline = headline;
      if (content != null) handle.setContent(_bodyOf(content)!);
      if (categories != null) {
        handle.setCategories([
          for (final raw in categories) raw! as String,
        ]);
      }
    });
    // The same handle, deliberately not re-resolved. `WebworkDom`'s contract
    // is that a handle "can never go stale in a way the document has not", and
    // it holds because the §2.3 API mutates a section in place rather than
    // replacing it — so this fragment is the one *after* the writes. A
    // re-resolve here was written first and removed when a mutation proved it
    // could not fail: code kept for a reason that is not true is worse than no
    // code, because the next reader believes the reason.
    return _scopedFragment(handle);
  },
);

final _moveSection = WebworkAgentTool(
  name: 'webwork_move_section',
  summary: 'Move a section\'s child slot to another parent or position.',
  isWrite: true,
  arguments: const WebworkToolSchema([
    _documentLocator,
    _sectionId,
    WebworkToolArgument('fromParentId', WebworkToolValueType.string,
        required: true),
    WebworkToolArgument('toParentId', WebworkToolValueType.string,
        required: true),
    WebworkToolArgument('toIndex', WebworkToolValueType.integer,
        required: true),
  ]),
  result: '{}',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final sectionId = arguments['sectionId']! as String;
    // Three targets, each written: the section moved, and the two child
    // lists it leaves and joins.
    context.admit(document, sectionId);
    final from =
        _admitted(context, document, arguments['fromParentId']! as String);
    _admitted(context, document, arguments['toParentId']! as String);
    final fromIndex = _slotOf(document, from, sectionId);
    _write(document, 'Agent: move section', () => from.children.move(
          fromIndex,
          arguments['toIndex']! as int,
          toParentId: arguments['toParentId']! as String,
        ));
    return const <String, Object?>{};
  },
);

final _deleteSection = WebworkAgentTool(
  name: 'webwork_delete_section',
  summary: 'Delete a section and the child slots that referenced it.',
  isWrite: true,
  arguments: const WebworkToolSchema([_documentLocator, _sectionId]),
  result: '{}',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final handle =
        _admitted(context, document, arguments['sectionId']! as String);
    _write(document, 'Agent: delete section', handle.delete);
    return const <String, Object?>{};
  },
);

final _createScriptSection = WebworkAgentTool(
  name: 'webwork_create_script_section',
  summary: 'Create a D33 script section holding source, optionally running it.',
  isWrite: true,
  arguments: const WebworkToolSchema([
    _documentLocator,
    WebworkToolArgument('headline', WebworkToolValueType.string,
        required: true),
    WebworkToolArgument('source', WebworkToolValueType.string, required: true),
    WebworkToolArgument('parentId', WebworkToolValueType.string),
    WebworkToolArgument('index', WebworkToolValueType.integer),
    WebworkToolArgument('run', WebworkToolValueType.boolean,
        description: 'Run the section once it exists.'),
  ]),
  result: '{sectionId, runResult?}',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final wantsRun = arguments['run'] == true;
    final parentId = arguments['parentId'] as String?;
    // The guard first, in its fixed order (D31 §2.2), then — for a run — the
    // run's own reach, then consent. All **before** the section is created: a
    // create that succeeded and a run that was then refused would leave the
    // caller holding a section it did not ask to exist on its own.
    if (parentId != null) _admitted(context, document, parentId);
    context.admitCreating(WebworkSectionType.script, parentId: parentId);
    if (wantsRun) context.admitWholeHandle();
    if (wantsRun && !context.allowScriptExecution) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.scriptExecutionDisabled,
        'Script execution is not enabled for this invocation.',
      );
    }
    final id = _uuid.v4();
    void create() => _write(document, 'Agent: create script section',
        () => document.dom.currentDocument.createSection(
          id: id,
          type: WebworkSectionType.script,
          headline: arguments['headline']! as String,
          content: const WebworkScriptCodec().contentFromScript(
            WebworkScript(source: arguments['source']! as String),
          ),
          parentId: parentId,
          index: arguments['index'] as int?,
        ));
    if (!wantsRun) {
      // Not `async`: a tool that declares `needsScriptExecution: false` is one
      // a script may call, and a script bridge is synchronous because
      // `D4rt.execute` is. An `async` body would return a Future on this
      // ordinary authoring path, where nothing is awaited.
      create();
      return {'sectionId': id};
    }
    // §3.3: the run's writes join the create's group — one undo entry for the
    // call, or nothing at all if the run fails. A section the run did not
    // survive is not left behind to look like a finished artefact.
    webworkAuditCallIsOneGroup();
    return document.runAsOneGroup('Create and run script', () async {
      create();
      final run = await context.runScriptSection(document, id, const []);
      return {'sectionId': id, 'runResult': run};
    });
  },
);

final _runScript = WebworkAgentTool(
  name: 'webwork_run_script',
  summary: 'Run an existing D33 script section.',
  isWrite: true,
  needsScriptExecution: true,
  arguments: const WebworkToolSchema([
    _documentLocator,
    _sectionId,
    WebworkToolArgument('arguments', WebworkToolValueType.array),
  ]),
  result: '{outcome, returnValue?, log[], mutationCount}',
  invoke: (context, arguments) {
    final document = context.resolve(arguments['documentLocator'] as String?);
    final sectionId = arguments['sectionId']! as String;
    final handle = _admitted(context, document, sectionId);
    // §3.4: the target is a section, never inline source — so a target of the
    // wrong type is a malformed call rather than something to coerce.
    if (handle.type != WebworkSectionType.script) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.invalidArgument,
        'The target section is not a script section.',
        argument: 'sectionId',
      );
    }
    // The run reaches the whole proxy, not only the section it runs.
    context.admitWholeHandle();
    if (!context.allowScriptExecution) {
      throw const WebworkAgentToolException(
        WebworkAgentErrorCode.scriptExecutionDisabled,
        'Script execution is not enabled for this invocation.',
      );
    }
    return context.runScriptSection(
      document,
      sectionId,
      (arguments['arguments'] as List?) ?? const [],
    );
  },
);

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

/// [id]'s handle, once the guard has admitted it (D31 §2.2) — the
/// target guarded as the running tool declares it, gates 1 → 5.
WebworkSectionHandle _admitted(
  WebworkAgentToolContext context,
  WebworkAgentDocument document,
  String id,
) {
  context.admit(document, id);
  return _requireSection(document, id);
}

/// [id]'s handle, or the §3.6 refusal.
///
/// One message for every absence — unknown id, absent section, a section the
/// handle does not carry — because §4.3 requires the surface not to be an
/// existence oracle.
WebworkSectionHandle _requireSection(
  WebworkAgentDocument document,
  String id,
) =>
    document.dom.currentDocument.section(id) ??
    (throw WebworkAgentToolException(
      WebworkAgentErrorCode.notFound,
      'No such section.',
      // The caller is told the same thing either way; the §6 trail is told
      // the truth (§4.3).
      auditReason: document.hides(id) ? webworkAuditPasswordExcluded : null,
    ));

/// [handle]'s D1 fragment as the proxy shows it: a child slot holding a
/// section the proxy leaves out becomes `{index, kind: 'opaque'}` — at its
/// index, so positions stay true, and carrying nothing else (D35 §4.2).
Map<String, Object?> _scopedFragment(WebworkSectionHandle handle) {
  final fragment = _sectionCodec.toMap(handle.rawSection);
  final children = fragment['children'];
  if (children is List) {
    final slots = handle.children;
    fragment['children'] = [
      for (var i = 0; i < children.length; i++)
        slots[i].isOpaque ? {'index': i, 'kind': 'opaque'} : children[i],
    ];
  }
  return fragment;
}

int _slotOf(
  WebworkAgentDocument document,
  WebworkSectionHandle parent,
  String sectionId,
) {
  final children = parent.children;
  for (var i = 0; i < children.length; i++) {
    if (children[i].isOpaque) continue;
    if (children[i].ref.sectionId == sectionId) return i;
  }
  throw WebworkAgentToolException(
    WebworkAgentErrorCode.notFound,
    'No such section.',
    auditReason:
        document.hides(sectionId) ? webworkAuditPasswordExcluded : null,
  );
}

Map<String, Object?>? _bodyOf(Object? raw) => raw == null
    ? null
    : {
        for (final entry in (raw as Map).entries)
          entry.key! as String: entry.value,
      };

/// Runs one write tool call's writes as **one** D2 §7 group on [document]
/// (D35 §3.1 step 4) — one undo entry, or every step rolled back newest-first
/// — and turns a model refusal into the §3.6 code for it.
///
/// Inside an agent run the group is a step of the run's group, as nested
/// groups are; outside one it is the call's own undo entry. Over a replica it
/// is not opened at all (see [WebworkAgentDocument.replica]).
///
/// `E_TRANSACTION_FAILED` names the step that failed (§3.6): one past the
/// mutations the call applied before it — counted on the handle's own meter,
/// which counts a mutation once it has applied.
///
/// A [WebworkDomBudgetException] is deliberately **not** translated: it ends
/// the run rather than the call, and a tool that reported it as
/// `E_TRANSACTION_FAILED` would invite a caller to retry a budget it has
/// already spent.
T _write<T>(WebworkAgentDocument document, String label, T Function() body) {
  final before = document.dom.mutationCount;
  int step() => document.dom.mutationCount - before + 1;
  // When the group rolls back, the §6 trail marks what the call wrote as
  // rolled back rather than applied.
  if (!document.replica) webworkAuditCallIsOneGroup();
  try {
    return document.runCallGroup(label, body);
  } on WebworkAgentToolException {
    rethrow;
  } on WebworkDomBudgetException {
    rethrow;
  } on WebworkDomVisibilityException catch (e) {
    // §4.4: the refusal names visibility, never what is not visible.
    throw WebworkAgentToolException(
      WebworkAgentErrorCode.subtreeNotFullyVisible,
      e.message,
      // Wave 1 hides exactly one kind of section, so this is the truth.
      auditReason: webworkAuditPasswordExcluded,
    );
  } on WebworkDomException catch (e) {
    throw _transactionFailed(step(), e.message);
  } on WebworkFormatException catch (e) {
    throw _transactionFailed(step(), e.message);
  } on RangeError catch (e) {
    throw WebworkAgentToolException(
      WebworkAgentErrorCode.invalidArgument,
      e.message?.toString() ?? 'Index out of range.',
      argument: 'toIndex',
    );
  } on ArgumentError catch (e) {
    // The mutation API refusing a call (D2 §8.3) — an id the document does
    // not hold, or one it already holds. The transaction did not happen.
    throw _transactionFailed(step(), '${e.message ?? e}');
  }
}

WebworkAgentToolException _transactionFailed(int step, String cause) =>
    WebworkAgentToolException(
      WebworkAgentErrorCode.transactionFailed,
      'Step $step failed and the call was rolled back: $cause',
      step: step,
    );
